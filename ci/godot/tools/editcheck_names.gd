# A second look at a script that compiles, for editcheck.gd: methods and properties that a value of a known type does not have. Godot
# says so only in a warning that is off by default (unsafe_method_access, unsafe_property_access), because a subtype may have them, so
# "sprite.set_texure()" and "scene.instance()" pass until the line runs. Here the warnings are on for one load, and a name counts only
# when nothing that could stand behind the type has it. Needs Godot 4.5 (Logger).
extends Logger

const WARNINGS: Array[String] = ["unsafe_method_access", "unsafe_property_access"]
const LIMIT: int = 8
const UNSURE: Array[String] = ["Object", "RefCounted", "Resource", "Node"]

# Errors logged before the second look: anything but a warning (1).
var errors: int = 0
var _file: String = ""
var _lines: Array[String] = []
var _texts: Array[String] = []
# C# declares a name in too many ways to tell a declaration from a use: any mention there counts.
var _csharp: String = ""


func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
	if _file == "":
		errors += 0 if error_type == 1 else 1
	elif file == _file:
		_lines.append("%d|%s" % [line, rationale if rationale != "" else code])


# The names nobody has, one per line: "49: Sprite2D has no method "set_texure"; did you mean "set_texture"?".
func look(path: String) -> Array[String]:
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
	for text: String in _lines:
		var m: RegExMatch = pattern.search(text)
		if m == null or m.get_string(4) == "Variant" or found.size() == LIMIT:
			continue
		var type: String = m.get_string(4)
		var name: String = m.get_string(3)
		if _somebody_has(type, name):
			continue
		var near: String = _closest(name, _members(type))
		# A plain node or object may be anything at run time, also a class of an add-on that is not installed: only a slip counts there.
		# A Timer or a Sprite2D is one, so any name it lacks counts.
		if near == "" and type in UNSURE:
			continue
		found.append("%s: %s has no %s \"%s\"%s" % [m.get_string(1), type, m.get_string(2), name, "; did you mean \"%s\"?" % near if near != "" else ""])
	return found


# Whether an engine class that extends the type, or any script of the project, has a member of this name.
func _somebody_has(type: String, name: String) -> bool:
	for other: String in ClassDB.get_class_list():
		if (not ClassDB.class_exists(type) or ClassDB.is_parent_class(other, type)) and name in _native_members(other, true):
			return true
	if _texts.is_empty():
		_read("res://")
	var declared: RegEx = RegEx.create_from_string("\\b(func|var|signal|const|enum|class)\\s+%s\\b" % name)
	return name in _csharp or _texts.any(func(text: String) -> bool: return text.contains(name) and declared.search(text) != null)


func _read(dir: String) -> void:
	for sub: String in DirAccess.get_directories_at(dir):
		if not sub.begins_with("."):
			_read(dir.path_join(sub))
	for file: String in DirAccess.get_files_at(dir):
		if file.ends_with(".gd"):
			_texts.append(FileAccess.get_file_as_string(dir.path_join(file)))
		elif file.ends_with(".cs"):
			_csharp += FileAccess.get_file_as_string(dir.path_join(file))


func _native_members(type: String, own: bool) -> Array[String]:
	var names: Array[String] = []
	for list: Array[Dictionary] in [ClassDB.class_get_method_list(type, own), ClassDB.class_get_property_list(type, own), ClassDB.class_get_signal_list(type, own)]:
		for member: Dictionary in list:
			names.append(member["name"])
	return names


func _members(type: String) -> Array[String]:
	var names: Array[String] = []
	var native: String = type
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		if entry["class"] != type:
			continue
		var script: Script = load(str(entry["path"])) as Script
		while script != null:
			for list: Array[Dictionary] in [script.get_script_method_list(), script.get_script_property_list(), script.get_script_signal_list()]:
				for member: Dictionary in list:
					names.append(member["name"])
			native = script.get_instance_base_type()
			script = script.get_base_script()
	if ClassDB.class_exists(native):
		names.append_array(_native_members(native, false))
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
