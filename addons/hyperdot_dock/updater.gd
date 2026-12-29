@tool
extends Node
## Brings Hyperdot up to date the way it was installed, and this dock from the copy that comes with Hyperdot.

## `problem` is empty when it went well; `old` and `new` are the kit's commits, equal when there was nothing new.
signal finished(problem: String, old: String, new: String)

const PipeProcess := preload("pipe_process.gd")
const ProgramLocator := preload("program_locator.gd")
const NAME := "hyperdot"
const DOCK := "addons/hyperdot_dock"
## Where the dock's files go that a new version replaces; each time a folder of its own, with the version and the time.
const BACKUP := "res://.godot/hyperdot_dock_%s_%d"
const MAX_SECONDS := 180.0

var is_running := false

var _process_ := PipeProcess.new()
var _steps: Array[PackedStringArray] = []
var _step := PackedStringArray()
var _commits := PackedStringArray()
var _output := PackedStringArray()
var _problem := ""
var _time_left := 0.0


func _ready() -> void:
	_process_.line_received.connect(func(text: String, _is_error: bool) -> void: _output.append(text))
	_process_.exited.connect(_on_step_done)


func _process(delta: float) -> void:
	_process_.poll()
	if not is_running or _problem:
		return
	_time_left -= delta
	if _time_left < 0:
		_problem = "It took too long and was stopped. Is the internet there?"
		_process_.kill()


func shutdown() -> void:
	_process_.shutdown()


## Updates the kit in `folder`. `claude` is Claude Code's program, for a kit that it installed.
func start(folder: String, claude: String) -> void:
	if is_running:
		return
	var git := ProgramLocator.find_program("git")
	if git == "":
		finished.emit("Git was not found on this computer.", "", "")
		return
	var ask_commit := PackedStringArray([git, "-C", folder, "rev-parse", "HEAD"])
	_steps = [ask_commit]
	if _is_from_claude(folder):
		if claude == "":
			finished.emit("Claude Code was not found on this computer.", "", "")
			return
		_steps.append(PackedStringArray([claude, "plugin", "marketplace", "update", NAME, "--json"]))
		# The copy that Claude Code uses outside this dock.
		if _read_json("installed_plugins.json").get("plugins", {}).has(NAME + "@" + NAME):
			_steps.append(PackedStringArray([claude, "plugin", "update", NAME + "@" + NAME, "--json"]))
	elif DirAccess.dir_exists_absolute(folder.path_join(".git")) and not ProjectSettings.globalize_path("res://").begins_with(folder + "/"):
		# Without a connection that stays open for later: git would seem to go on.
		_steps.append(PackedStringArray([git, "-C", folder, "-c", "core.sshCommand=ssh -o ControlMaster=no -o ControlPath=none -o BatchMode=yes", "pull", "--ff-only"]))
	else:
		finished.emit("This Hyperdot is part of another repository: %s. Update it there; the dock notices by itself." % folder, "", "")
		return
	_steps.append(ask_commit)
	_commits.clear()
	_problem = ""
	_time_left = MAX_SECONDS
	is_running = true
	_next()


## The version of the dock that comes with the kit in `folder`, when it is newer than this one; else empty.
static func newer_dock(folder: String) -> String:
	var theirs := _version_in(folder.path_join(DOCK))
	return theirs if theirs and _is_newer(theirs, _version_in("res://" + DOCK)) else ""


## Puts the kit's dock in the place of this one. For right before a restart: Godot must not go on with half of each.
static func replace_dock(folder: String) -> String:
	var here := "res://" + DOCK
	var files := {}
	for path in _files_in(folder.path_join(DOCK)):
		files[path] = FileAccess.get_file_as_bytes(folder.path_join(DOCK).path_join(path))
		if FileAccess.get_open_error() != OK:
			return "Could not read %s." % path
	if not files.has("plugin.cfg"):
		return "The new dock is not complete."
	var backup := BACKUP % [_version_in(here), int(Time.get_unix_time_from_system())]
	var old := {}
	for path in _files_in(here):
		old[path] = FileAccess.get_file_as_bytes(here.path_join(path))
		if FileAccess.get_open_error() != OK or not _write(backup.path_join(path), old[path]):
			return "Could not keep a copy of the old dock, so nothing was changed."
	for path: String in files:
		if not _write(here.path_join(path), files[path]):
			for one: String in old:
				_write(here.path_join(one), old[one])
			return "Could not write %s. The old dock is back in place; a copy of it is in %s." % [path, backup]
	for path: String in old:
		if not files.has(path) and not files.has(path.trim_suffix(".uid")):
			DirAccess.remove_absolute(here.path_join(path))
	return ""


func _next() -> void:
	if _steps.is_empty() or _problem:
		is_running = false
		finished.emit(_problem, _commits[0] if _commits else "", _commits[-1] if _commits else "")
		return
	_step = _steps.pop_front()
	_output.clear()
	# Messages in English, to tell a failure by, and no question that nobody would see.
	var before := {"LC_ALL": "C", "GIT_TERMINAL_PROMPT": "0"}
	for key: String in before:
		var value: String = before[key]
		before[key] = OS.get_environment(key) if OS.has_environment(key) else null
		OS.set_environment(key, value)
	var error := _process_.start(_step[0], _step.slice(1))
	for key: String in before:
		if before[key] == null:
			OS.unset_environment(key)
		else:
			OS.set_environment(key, before[key])
	if error != OK:
		_problem = "Could not start %s." % _step[0]
		_next()


func _on_step_done() -> void:
	if _problem == "":
		if _step.has("rev-parse"):
			_commits.append(_output[0].strip_edges() if _output else "")
		elif _step.has("--json"):
			# Only its own word counts as done.
			_problem = _say_failure()
			for line in _output:
				var json := JSON.new()
				if json.parse(line) == OK and json.data is Dictionary and json.data.has("outcome"):
					_problem = "" if json.data.outcome == "ok" else str(json.data.get("message", _problem))
		elif not _says(["Already up to date", "Updating "]) or _says(["error: ", "fatal: "]):
			_problem = _say_failure()
	_next()


func _says(starts: Array) -> bool:
	return Array(_output).any(func(line: String) -> bool: return starts.any(func(start: String) -> bool: return line.begins_with(start)))


func _say_failure() -> String:
	for line in _output:
		if line.begins_with("fatal: ") or line.begins_with("error: "):
			return line.substr(7)
	var said := " ".join(_output).strip_edges().left(300)
	return said if said else "%s said nothing." % _step[0].get_file()


## Whether Claude Code fetched this kit itself, not only knows the folder.
static func _is_from_claude(folder: String) -> bool:
	var known: Variant = _read_json("known_marketplaces.json").get(NAME)
	if not known is Dictionary or str(known.get("installLocation", "")).replace("\\", "/").trim_suffix("/") != folder:
		return false
	var source: Variant = known.get("source")
	return source is Dictionary and source.get("source") not in ["directory", "file"]


static func _read_json(file_name: String) -> Dictionary:
	var path := ProgramLocator.claude_folder().path_join("plugins").path_join(file_name)
	var json := JSON.new()
	if FileAccess.file_exists(path) and json.parse(FileAccess.get_file_as_string(path)) == OK and json.data is Dictionary:
		return json.data
	return {}


static func _version_in(folder: String) -> String:
	var config := ConfigFile.new()
	return str(config.get_value("plugin", "version", "")) if config.load(folder.path_join("plugin.cfg")) == OK else ""


static func _is_newer(one: String, other: String) -> bool:
	var ones := one.split(".")
	var others := other.split(".")
	for index in maxi(ones.size(), others.size()):
		var difference := (ones[index].to_int() if index < ones.size() else 0) - (others[index].to_int() if index < others.size() else 0)
		if difference:
			return difference > 0
	return false


static func _files_in(folder: String, below := "") -> PackedStringArray:
	var files := PackedStringArray()
	if not DirAccess.dir_exists_absolute(folder.path_join(below)):
		return files
	for name in DirAccess.get_files_at(folder.path_join(below)):
		files.append(below.path_join(name))
	for name in DirAccess.get_directories_at(folder.path_join(below)):
		files.append_array(_files_in(folder, below.path_join(name)))
	return files


static func _write(path: String, bytes: PackedByteArray) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	return file != null and file.store_buffer(bytes) != false and file.get_error() == OK
