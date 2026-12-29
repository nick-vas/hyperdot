class_name SandboxedMods
extends Node
## Runs player-made scripts inside godot-sandbox (libriscv/godot-sandbox), with its restrictions switched on: a mod reaches only
## what `api` gives it. A mod is a folder under `folder` holding mod.json {"id", "name", "version", "entry"} and one .sgd script
## with `func mod_init(api)`. A mod can still use up the computer's memory and crash the game: see `started_safe`.

signal mod_loaded(id: String)
signal mod_failed(id: String, reason: String)

const API_VERSION := 1
const MAX_MANIFEST_BYTES := 16 * 1024
const MAX_SOURCE_BYTES := 256 * 1024
const MAX_FAULTS := 30  ## a mod that is refused or runs too long this often is stopped
const FRAME_MS := 2.0  ## what one mod may take of a frame, _process and _physics_process together
const MAX_LATE_MS := 250.0  ## a mod that is this much behind that is stopped; frames under FRAME_MS make it good again
const LIMITS := {"execution_timeout": 50, "memory_max": 32, "allocations_max": 8000, "references_max": 100, "coroutines_max": 16}
const CALLBACKS := {&"_process": &"set_process", &"_physics_process": &"set_physics_process"}
const NOT_COMPILED := "it does not compile"

@export var folder := "user://script_mods"
@export var marker := "user://script_mods_running"

## func(id: String) -> Dictionary: what a mod may use. Build a new one for each mod; bind the id to every Callable in it.
var api := Callable()
## func(id: String, object: Object, property: String, is_write: bool) -> bool. Not set: every property is refused.
var allow_property := Callable()
## func(id: String, object: Object, method: String) -> bool. Not set: every method is refused.
var allow_method := Callable()
## True when the last run ended while mods were loaded (a crash, or a kill): load_all() then loads nothing until clear_crash().
var started_safe := false

var _mods: Dictionary[String, Node] = {}
var _callbacks: Dictionary[String, Array] = {}
var _late_ms: Dictionary[String, float] = {}


static func is_available() -> bool:
	return ClassDB.class_exists(&"SafeGDScript")


func _enter_tree() -> void:
	started_safe = FileAccess.file_exists(marker)


func _exit_tree() -> void:
	unload_all()


func clear_crash() -> void:
	DirAccess.remove_absolute(marker)
	started_safe = false


func load_all() -> int:
	if not is_available():
		mod_failed.emit("", "godot-sandbox is not installed or has no library for this platform")
		return 0
	if started_safe or not DirAccess.dir_exists_absolute(folder):
		return 0
	var names := Array(DirAccess.get_directories_at(folder))
	names.sort()
	for dir_name: String in names:
		load_mod(folder.path_join(dir_name))
	return _mods.size()


func get_mod(id: String) -> Node:
	return _mods.get(id)


func unload_all() -> void:
	for id: String in _mods:
		_mods[id].queue_free()
	_mods.clear()
	_callbacks.clear()
	_late_ms.clear()
	if not started_safe and FileAccess.file_exists(marker):
		DirAccess.remove_absolute(marker)


func load_mod(dir: String) -> Node:
	var manifest := _read_manifest(dir)
	var id := str(manifest.get("id", dir.get_file()))
	if manifest.has("problem"):
		return _fail(id, manifest["problem"])
	return load_source(id, FileAccess.get_file_as_string(dir.path_join(manifest["entry"])))


## Loads a mod from its text; the hostile-mod test uses this too, so it tests the path that players' mods take.
func load_source(id: String, source: String) -> Node:
	if not id.is_valid_ascii_identifier() or _mods.has(id):
		return _fail(id, "the id must be a new plain name (letters, digits, underscore)")
	if started_safe:
		return _fail(id, "mods are off: the game stopped unexpectedly while they ran")
	if source.to_utf8_buffer().size() > MAX_SOURCE_BYTES:
		return _fail(id, "the script is larger than %d bytes" % MAX_SOURCE_BYTES)
	# The marker is written before any mod code runs, so a crash in the first line of a mod is remembered too.
	if not FileAccess.file_exists(marker):
		var file := FileAccess.open(marker, FileAccess.WRITE)
		if file:
			file.close()
	var script: Script = ClassDB.instantiate(&"SafeGDScript")
	# An empty program first: the sandbox then exists, and is restricted, before the mod's own variables run code.
	script.call("set_source_code", "func __start():\n\tpass\n")
	var mod := Node.new()
	mod.name = id
	mod.set_script(script)
	_restrict(mod, id)
	if not bool(mod.get("restrictions")):
		mod.free()
		return _fail(id, "the sandbox did not accept its restrictions")
	script.call("set_source_code", source)
	var problem := str(script.call("get_compile_error"))
	if problem != "":
		problem = "%s: %s" % [NOT_COMPILED, problem]
	elif not _declares(mod, "mod_init", 1):
		problem = "no mod_init(api) function"
	for method: Dictionary in mod.get_method_list():
		if problem == "" and method["name"] in CALLBACKS and (method["args"] as Array).size() != 1:
			problem = "%s must take one argument, the time since the last call" % method["name"]
	if problem == "" and faults(mod) > 0:
		problem = "a member variable did something that is not allowed"
	if problem == "":
		_mods[id] = mod  # the api's functions may ask for it
		# A copy: making it read-only must not make the game's own arrays and dictionaries read-only.
		var granted: Dictionary = (api.call(id) as Dictionary).duplicate(true) if api.is_valid() else {}
		_freeze(granted)
		mod.call("mod_init", granted)
		if faults(mod) > 0:
			_mods.erase(id)
			problem = "mod_init did something that is not allowed, or ran too long"
	if problem != "":
		mod.free()
		return _fail(id, problem)
	_late_ms[id] = 0.0
	# has_method: true only for the mod's own function, not for Node's virtual one.
	_callbacks[id] = CALLBACKS.keys().filter(func(callback: StringName) -> bool: return mod.has_method(callback))
	add_child(mod)
	for callback: StringName in CALLBACKS:
		mod.call(CALLBACKS[callback], false)  # the loader calls them, with a clock
	mod_loaded.emit(id)
	return mod


## Every refusal and every timeout counts one here.
static func faults(mod: Node) -> int:
	return int(mod.get("monitor_exceptions"))


## Calls a function of a mod and counts its time. Use it for the game's own calls into mods as well.
func call_mod(id: String, method: StringName, arguments: Array = []) -> Variant:
	if not _mods.has(id):
		return null
	var start := Time.get_ticks_usec()
	var result: Variant = _mods[id].callv(method, arguments)
	if _late_ms.has(id):
		_late_ms[id] += (Time.get_ticks_usec() - start) / 1000.0
	return result


func _process(delta: float) -> void:
	for id: String in _mods.keys():
		if &"_process" in _callbacks.get(id, []):
			call_mod(id, &"_process", [delta])
		if not _mods.has(id):
			continue  # its own call unloaded it
		_late_ms[id] = maxf(0.0, _late_ms[id] - FRAME_MS)
		if faults(_mods[id]) >= MAX_FAULTS:
			_stop(id, "it kept doing what is not allowed, or ran too long")
		elif _late_ms[id] > MAX_LATE_MS:
			_stop(id, "it is too slow")


func _physics_process(delta: float) -> void:
	for id: String in _mods.keys():
		if &"_physics_process" in _callbacks.get(id, []):
			call_mod(id, &"_physics_process", [delta])


func _stop(id: String, reason: String) -> void:
	_mods[id].queue_free()
	_mods.erase(id)
	_callbacks.erase(id)
	_late_ms.erase(id)
	_fail(id, "stopped: " + reason)


func _restrict(mod: Node, id: String) -> void:
	mod.set("restrictions", true)
	for limit: String in LIMITS:
		mod.set(limit, LIMITS[limit])
	mod.call("set_resource_allowed_callback", func(_sandbox: Object, _path: String) -> bool: return false)
	if allow_property.is_valid():
		mod.call("set_property_allowed_callback", func(_sandbox: Object, object: Object, property: String, is_write: bool) -> bool:
			return allow_property.call(id, object, property, is_write))
	if allow_method.is_valid():
		mod.call("set_method_allowed_callback", func(_sandbox: Object, object: Object, method: String) -> bool:
			return allow_method.call(id, object, method))


# JSON, not ConfigFile: a ConfigFile can build engine objects from its text; JSON gives only data.
func _read_manifest(dir: String) -> Dictionary:
	var path := dir.path_join("mod.json")
	if not FileAccess.file_exists(path):
		return {"problem": "no mod.json"}
	if FileAccess.get_size(path) > MAX_MANIFEST_BYTES:
		return {"problem": "mod.json is too large"}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary:
		return {"problem": "mod.json is not a JSON object"}
	var manifest: Dictionary = json.data
	var entry: Variant = manifest.get("entry")
	if not entry is String or entry != str(entry).get_file() or str(entry).get_extension() != "sgd":
		return {"id": manifest.get("id", dir.get_file()), "problem": "\"entry\" must name a .sgd file in the mod's own folder"}
	if FileAccess.get_size(dir.path_join(entry)) > MAX_SOURCE_BYTES or not FileAccess.file_exists(dir.path_join(entry)):
		return {"id": manifest.get("id", dir.get_file()), "problem": "the entry script is missing or too large"}
	if int(manifest.get("api", API_VERSION)) > API_VERSION:
		return {"id": manifest.get("id", dir.get_file()), "problem": "it needs a newer version of the game"}
	return manifest


func _fail(id: String, reason: String) -> Node:
	mod_failed.emit(id, reason)
	return null


func _declares(mod: Node, method_name: String, arguments: int) -> bool:
	for method: Dictionary in mod.get_method_list():
		if method["name"] == method_name:
			return (method["args"] as Array).size() == arguments
	return false


func _freeze(value: Variant) -> void:
	if value is Dictionary and not (value as Dictionary).is_read_only():
		(value as Dictionary).make_read_only()
		for key: Variant in value:
			_freeze(value[key])
	elif value is Array and not (value as Array).is_read_only():
		(value as Array).make_read_only()
		for item: Variant in value:
			_freeze(item)
