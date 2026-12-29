@tool
extends RefCounted
## Files and lines Claude and Hyperdot name, and opening them in the editor.

static var _line_number := RegEx.create_from_string("(?::(\\d+)(?::\\d+)?|#L(\\d+)\\S*)$")


## The full path of a file named in text, with its line: `{path, line}`; empty when there is no such file.
static func find(text: String) -> Dictionary:
	var line := 0
	var number := _line_number.search(text)
	if number:
		line = (number.get_string(1) + number.get_string(2)).to_int()
		text = text.left(number.get_start())
	if text.get_extension() == "" or text.contains("\n") or text.contains("*"):
		return {}
	var path := text.replace("\\", "/")
	# On Windows only asking whether a file on another computer exists would send it the user's login.
	if path.begins_with("//"):
		return {}
	if not path.is_absolute_path():
		path = "res://" + path.trim_prefix("./")
	path = ProjectSettings.localize_path(path)
	return {"path": path, "line": line} if FileAccess.file_exists(path) else {}


static func open(place: Dictionary) -> void:
	var path: String = place.path
	if not path.begins_with("res://"):
		OS.shell_show_in_file_manager(path)
	elif path.get_extension() in ["tscn", "scn"]:
		EditorInterface.open_scene_from_path(path)
	elif ResourceLoader.exists(path, "Script"):
		EditorInterface.edit_script(load(path), maxi(1, place.line))
		EditorInterface.set_main_screen_editor("Script")
	else:
		EditorInterface.select_file(path)


## A path as the user knows it: inside the project it starts with res://.
static func short(path: String) -> String:
	return ProjectSettings.localize_path(path.replace("\\", "/"))
