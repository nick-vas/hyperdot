@tool
extends RefCounted
## The open scenes and their files, which Claude changes beside the editor: shows its changes and never saves over them.

## When the file of each open scene was last changed, as the editor knows it.
static var _times := {}
## When the file of each open script last held what the editor shows.
static var _script_times := {}


## The scene's file is now what the editor shows.
static func remember(path: String) -> void:
	_times[path] = FileAccess.get_modified_time(path)


## A script that comes into view the first time has just been read from its file.
static func remember_script(script: Script) -> void:
	if script and not _script_times.has(script.resource_path):
		_script_times[script.resource_path] = FileAccess.get_modified_time(script.resource_path)


## Takes in what changed on disk. Godot does that when its window gets the focus back, which does not happen while Claude works
## inside it. Returns the scenes that were loaded again; about those with the user's own changes, and scripts, Godot asks.
static func refresh() -> PackedStringArray:
	var loaded := PackedStringArray()
	var unsaved := _unsaved()
	_forget_closed()
	for path: String in _changed():
		if not unsaved.has(path):
			EditorInterface.reload_scene_from_path(path)
			remember(path)
			loaded.append(path)
	# Notes which scripts are still the same as their files.
	_scripts_changed_twice()
	EditorInterface.get_base_control().get_tree().root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	return loaded


## Saves the scenes the user changed, and with them Godot saves the scripts. Returns the scenes and scripts that were also
## changed on disk; when there are any, nothing is saved.
static func save() -> PackedStringArray:
	var unsaved := _unsaved()
	_forget_closed()
	var both := PackedStringArray(_changed().filter(func(path: String) -> bool: return unsaved.has(path)))
	both.append_array(_scripts_changed_twice())
	if both or unsaved.is_empty():
		return both
	# To save all scenes Godot stops the running game, and asks for a name for a new one. Then only the one in front is saved.
	if EditorInterface.is_playing_scene() or unsaved.has(""):
		var root := EditorInterface.get_edited_scene_root()
		if root and root.scene_file_path and unsaved.has(root.scene_file_path):
			EditorInterface.save_scene()
	else:
		EditorInterface.save_all_scenes()
	return both


static func _changed() -> Array:
	return _times.keys().filter(func(path: String) -> bool: return FileAccess.file_exists(path) and FileAccess.get_modified_time(path) != _times[path])


## The open scripts whose file has changed while the editor shows another text.
static func _scripts_changed_twice() -> PackedStringArray:
	var found := PackedStringArray()
	var shown := {}
	for editor in EditorInterface.get_script_editor().get_open_script_editors():
		var base: Control = editor.get_base_editor()
		if base is TextEdit:
			shown[(base as TextEdit).text] = true
	var scripts := EditorInterface.get_script_editor().get_open_scripts()
	for path: String in _script_times.keys():
		if not scripts.any(func(script: Script) -> bool: return script.resource_path == path):
			_script_times.erase(path)
	for script in scripts:
		var path := script.resource_path
		if not FileAccess.file_exists(path) or path.contains("::"):
			continue
		var time := FileAccess.get_modified_time(path)
		if shown.has(FileAccess.get_file_as_string(path).replace("\r\n", "\n")):
			_script_times[path] = time
		elif _script_times.has(path) and _script_times[path] != time:
			found.append(path)
	return found


static func _forget_closed() -> void:
	var open := EditorInterface.get_open_scenes()
	for path: String in _times.keys():
		if not open.has(path):
			_times.erase(path)
	for path in open:
		if not _times.has(path):
			remember(path)


static func _unsaved() -> PackedStringArray:
	if EditorInterface.has_method("get_unsaved_scenes"):
		return EditorInterface.call("get_unsaved_scenes")
	# Older versions of Godot only show it, on the scenes' tabs.
	var open := EditorInterface.get_open_scenes()
	for tabs in EditorInterface.get_base_control().find_children("*", "EditorSceneTabs", true, false):
		for bar: TabBar in tabs.find_children("*", "TabBar", true, false):
			if bar.tab_count == open.size():
				return PackedStringArray(range(open.size()).filter(func(index: int) -> bool: return bar.get_tab_title(index).ends_with("(*)")).map(func(index: int) -> String: return open[index]))
	# A scene without a file is open too: which tab is which is not certain.
	return open
