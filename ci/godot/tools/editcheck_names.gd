# A second look at a script that compiles, for editcheck.gd: methods and properties that a value of a known type does not have. Godot
# says so only in a warning that is off by default (unsafe_method_access, unsafe_property_access), because a subtype may have them, so
# "sprite.set_texure()" and "scene.instance()" pass until the line runs. Here the warnings are on for one load, and a name counts only
# when nothing that could stand behind the type has it. Needs Godot 4.5 (Logger).
extends Logger

const WARNINGS: Array[String] = ["unsafe_method_access", "unsafe_property_access"]
const LIMIT: int = 8
const UNSURE: Array[String] = ["Object", "RefCounted", "Resource", "Node"]
# What these have is known only at run time: a page's objects, Java's, and a script's own static members.
const ANYTHING: Array[String] = ["JavaScriptObject", "JavaObject", "JavaClass", "Script", "GDScript", "CSharpScript"]
# How long the search for the names may take, in milliseconds. What was not looked up by then is not reported.
const BUDGET: int = 1000

# Errors logged before the second look: anything but a warning (1).
var errors: int = 0
var _file: String = ""
var _lines: Array[String] = []
var _texts: Array[String] = []
# C# declares a name in too many ways to tell a declaration from a use: any mention there counts.
var _csharp: String = ""
var _deadline: int = 0
# Folders already read, by their real path.
var _seen: Dictionary[String, bool] = {}
# Engine classes that declare a member, by its name.
var _owners: Dictionary[String, PackedStringArray] = {}
var _answers: Dictionary[String, bool] = {}
var _listed: Dictionary[String, Array] = {}
# Whether a class of the project answers for names it does not declare, by class.
var _answering: Dictionary[String, bool] = {}


func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
	if _file == "":
		errors += 0 if error_type == 1 else 1
	elif file == _file:
		_lines.append("%d|%s" % [line, rationale if rationale != "" else code])


# The names nobody has, one per line: "49: Sprite2D has no method "set_texure"; did you mean "set_texture"?".
func look(path: String) -> Array[String]:
	ProjectSettings.set_setting("debug/gdscript/warnings/enable", true)
	for warning: String in WARNINGS:
		ProjectSettings.set_setting("debug/gdscript/warnings/" + warning, 2)
	# The compiler reads the settings when they are announced, which Godot does at the end of the frame. Announced here instead: waiting
	# would run the game's autoloads.
	ProjectSettings.settings_changed.emit()
	_file = path
	# What it uses is compiled already, so only this file is judged by the raised warnings.
	var _script: Resource = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	OS.remove_logger(self)
	var pattern: RegEx = RegEx.create_from_string("^(\\d+)\\|.*?(method|property) \"(\\w+)(?:\\(\\))?\" is not present on the inferred type \"([\\w.]+)\"")
	var found: Array[String] = []
	_deadline = Time.get_ticks_msec() + BUDGET
	var own: String = FileAccess.get_file_as_string(path)
	for text: String in _lines:
		var m: RegExMatch = pattern.search(text)
		if m == null or m.get_string(4) == "Variant" or found.size() == LIMIT:
			continue
		var type: String = m.get_string(4)
		var name: String = m.get_string(3)
		var has: bool = _somebody_has(type, name)
		if _late():
			break
		if has:
			continue
		var kind: String = m.get_string(2)
		# The file asks for the name first, with has_method("name") or "name" in thing; or the type answers for any property.
		if RegEx.create_from_string("\\bhas_\\w+\\s*\\(\\s*&?[\"']%s[\"']|[\"']%s[\"']\\s+(?:not\\s+)?in\\b" % [name, name]).search(own) != null or (kind == "property" and _answers_for_any(type)):
			continue
		var near: String = _closest(name, _members(type, kind))
		# On a plain object, isConnected beside is_connected is a plugin's own way of writing, not a slip.
		if type in ["Object", "RefCounted"] and near == name.to_snake_case():
			near = ""
		# A plain node or object may be anything at run time, also a class of an add-on that is not installed: only a slip counts there.
		# A Timer or a Sprite2D is one, so any name it lacks counts.
		# So does a property where some script answers for names it does not declare (_get).
		if near == "" and (type in UNSURE or (kind == "property" and (_declared("_get") or " _Get(" in _csharp))):
			continue
		found.append("%s: %s has no %s \"%s\"%s" % [m.get_string(1), type, kind, name, "; did you mean \"%s\"?" % near if near != "" else ""])
	return found


# Whether the class, one of the project's, has a _get or a C# _Get of its own.
func _answers_for_any(type: String) -> bool:
	if not _answering.has(type):
		var native: Array[String] = _members(type, "method")
		_answering[type] = not ClassDB.class_exists(type) and ("_get" in native or "_Get" in native)
	return _answering[type]


# Whether an engine class that extends the type, or any script of the project, has a member of this name.
func _somebody_has(type: String, name: String) -> bool:
	if name == "script" or type in ANYTHING:
		return true
	var key: String = type + "|" + name
	if not _answers.has(key):
		_answers[key] = _search(type, name)
	return _answers[key]


func _search(type: String, name: String) -> bool:
	if _owners.is_empty():
		for owner: String in ClassDB.get_class_list():
			for member: String in _native_members(owner, true, ""):
				var owners: PackedStringArray = _owners.get(member, PackedStringArray())
				var _more: bool = owners.append(owner)
				_owners[member] = owners
	var known: bool = ClassDB.class_exists(type)
	for owner: String in _owners.get(name, PackedStringArray()):
		if not known or ClassDB.is_parent_class(owner, type):
			return true
	return _declared(name)


# Whether a script of the project declares the name.
func _declared(name: String) -> bool:
	if _seen.is_empty():
		_read("res://", ProjectSettings.globalize_path("res://").trim_suffix("/"))
	if name in _csharp:
		return true
	# The values of an enum without a name are members too.
	var declared: RegEx = RegEx.create_from_string("\\b(?:(?:func|var|signal|const|enum|class)\\s+%s\\b|enum\\s*\\{(?:#[^\\n]*+|[^}#])*?\\b%s\\b)" % [name, name])
	for text: String in _texts:
		if text.contains(name) and declared.search(text) != null:
			return true
	return false


# Reads every script of the project, also those kept inside scenes. A linked folder is read once, so a link to a folder above it ends.
func _read(dir: String, real: String) -> void:
	if _seen.has(real) or _late():
		return
	_seen[real] = true
	var access: DirAccess = DirAccess.open(dir)
	if access == null:
		return
	for sub: String in access.get_directories():
		if sub.begins_with("."):
			continue
		var target: String = real.path_join(sub)
		if access.is_link(sub):
			var link: String = access.read_link(sub)
			target = link.simplify_path() if link.is_absolute_path() else real.path_join(link).simplify_path()
		_read(dir.path_join(sub), target)
	for file: String in access.get_files():
		if _late():
			return
		if file.ends_with(".gd"):
			_texts.append(FileAccess.get_file_as_string(dir.path_join(file)))
		elif file.ends_with(".tscn") or file.ends_with(".tres"):
			var text: String = FileAccess.get_file_as_string(dir.path_join(file))
			if text.contains("script/source"):
				_texts.append(text)
		elif file.ends_with(".cs"):
			_csharp += FileAccess.get_file_as_string(dir.path_join(file))


func _late() -> bool:
	return Time.get_ticks_msec() > _deadline


# Only the methods ("method"), only what is read like a property ("property"), or both ("").
func _native_members(type: String, own: bool, kind: String) -> Array[String]:
	var lists: Array = []
	if kind != "property":
		lists.append(ClassDB.class_get_method_list(type, own))
	if kind != "method":
		lists.append(ClassDB.class_get_property_list(type, own))
		lists.append(ClassDB.class_get_signal_list(type, own))
	var names: Array[String] = _names_in(lists)
	if kind != "method":
		names.append_array(ClassDB.class_get_integer_constant_list(type, own))
		names.append_array(ClassDB.class_get_enum_list(type, own))
	return names


func _names_in(lists: Array) -> Array[String]:
	var names: Array[String] = []
	for list: Array in lists:
		for member: Dictionary in list:
			names.append(member["name"])
	return names


func _members(type: String, kind: String) -> Array[String]:
	var key: String = type + "|" + kind
	if _listed.has(key):
		return _listed[key]
	var names: Array[String] = []
	var native: String = type
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		if entry["class"] != type:
			continue
		var script: Script = load(str(entry["path"])) as Script
		while script != null:
			if kind == "method":
				names.append_array(_names_in([script.get_script_method_list()]))
			else:
				names.append_array(_names_in([script.get_script_property_list(), script.get_script_signal_list()]))
			native = script.get_instance_base_type()
			script = script.get_base_script()
	if ClassDB.class_exists(native):
		names.append_array(_native_members(native, false, kind))
	_listed[key] = names
	return names


# The name at most two slips away (one for a short name), or "".
func _closest(key: String, names: Array[String]) -> String:
	var best: String = ""
	var least: int = 3
	for name: String in names:
		if absi(name.length() - key.length()) > 2:
			continue
		var slips: int = _slips(key, name)
		if slips < least and slips <= maxi(1, floori(name.length() / 3.0)):
			best = name
			least = slips
	return best


# How many letters to add, drop, change or swap with the next one to make a into b.
func _slips(a: String, b: String) -> int:
	var above: PackedInt32Array = []
	var before: PackedInt32Array = PackedInt32Array(range(b.length() + 1))
	for i: int in a.length():
		var row: PackedInt32Array = [i + 1]
		for j: int in b.length():
			var least: int = mini(mini(before[j + 1], row[j]) + 1, before[j] + (0 if a[i] == b[j] else 1))
			if i > 0 and j > 0 and a[i] == b[j - 1] and a[i - 1] == b[j]:
				least = mini(least, above[j - 1] + 1)
			var _more: bool = row.append(least)
		above = before
		before = row
	return before[b.length()]
