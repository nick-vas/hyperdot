@tool
extends RefCounted
## The open scenes and their files, which Claude changes beside the editor: shows its changes and never saves over them.

## When the file of each open scene was last changed, as the editor knows it.
static var _times := {}
## The MD5 of each open script's or shader's text when its file last held what the editor shows.
static var _known_texts := {}
## The texts whose changes `save` could not save: Godot has no way for it.
static var left := PackedStringArray()


## The scene's file is now what the editor shows.
static func remember(path: String) -> void:
	_times[path] = FileAccess.get_modified_time(path)


## Another scene is in front, which may just have been opened: its file is still what the editor shows.
static func follow() -> void:
	_forget_closed()


## A script that comes into view the first time has just been read from its file.
static func remember_script(script: Script) -> void:
	if script and not _known_texts.has(script.resource_path):
		_known_texts[script.resource_path] = _read(script.resource_path).md5_text()


## The editor wrote a script or shader, also when the user saved it: its file is now what the editor showed.
static func remember_text(resource: Resource) -> void:
	if _known_texts.has(resource.resource_path):
		_known_texts[resource.resource_path] = _read(resource.resource_path).md5_text()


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
	# Notes which scripts and shaders are still the same as their files.
	_compare_texts()
	EditorInterface.get_base_control().get_tree().root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	return loaded


## Saves the scenes and scripts the user changed. Returns the scenes, scripts and shaders that were also changed on disk; when
## there are any, nothing is saved, as Godot saves scripts and shaders together with a scene.
static func save() -> PackedStringArray:
	var unsaved := _unsaved()
	_forget_closed()
	var both := PackedStringArray(_changed().filter(func(path: String) -> bool: return unsaved.has(path)))
	var texts := _compare_texts()
	both.append_array(texts.both)
	if both:
		return both
	var root := EditorInterface.get_edited_scene_root()
	var has_file := root != null and root.scene_file_path != ""
	if not unsaved.is_empty():
		# To save all scenes Godot stops the running game, and asks for a name for a new one. Then only the one in front is saved.
		if EditorInterface.is_playing_scene() or unsaved.has(""):
			if has_file and unsaved.has(root.scene_file_path):
				EditorInterface.save_scene()
		else:
			EditorInterface.save_all_scenes()
	# Without an unsaved scene, and for some versions of Godot with one, the scripts are left.
	var scripts := EditorInterface.get_script_editor()
	if scripts.has_method("save_all_scripts"):
		scripts.call("save_all_scripts")
	elif has_file and Array(_compare_texts().mine).any(func(path: String) -> bool: return path.get_extension() in ["gd", "cs"]):
		# Older versions save the scripts with the scene in front.
		EditorInterface.save_scene()
	left = _compare_texts().mine
	return both


static func _changed() -> Array:
	return _times.keys().filter(func(path: String) -> bool: return FileAccess.file_exists(path) and FileAccess.get_modified_time(path) != _times[path])


## The open scripts, shaders and other texts that are not as their files: `mine` are those the user changed, `both` those whose
## file has changed too.
static func _compare_texts() -> Dictionary:
	var found := {"mine": PackedStringArray(), "both": PackedStringArray()}
	var shown := {}
	for code: CodeEdit in EditorInterface.get_base_control().find_children("*", "CodeEdit", true, false):
		shown[code.text.md5_text()] = true
	var editor := EditorInterface.get_script_editor()
	var unsaved: Variant = editor.call("get_unsaved_files") if editor.has_method("get_unsaved_files") else null
	var open := _open_texts()
	for path: String in _known_texts.keys():
		if not open.has(path):
			_known_texts.erase(path)
	for path: String in open:
		var on_disk := _read(path).md5_text()
		if shown.has(on_disk):
			_known_texts[path] = on_disk
			continue
		if not _known_texts.has(path):
			# A shader is still here as it was opened; of another text the file is all there is to go by.
			var shader: Resource = load(path) if path.get_extension() in ["gdshader", "gdshaderinc"] and ResourceLoader.has_cached(path) else null
			_known_texts[path] = str(shader.get("code")).replace("\r\n", "\n").md5_text() if shader else on_disk
		# Godot may be set not to load a changed file again. It leaves one that it does not count as unsaved, but for a shader; an
		# older version does not tell which those are.
		if _known_texts[path] != on_disk and unsaved != null and not unsaved.has(path) and not path.get_extension() in ["gdshader", "gdshaderinc"]:
			continue
		found["mine" if _known_texts[path] == on_disk else "both"].append(path)
	return found


## The paths of the texts open in the script and shader editors, as the keys. Both show them as tooltips in their lists.
static func _open_texts() -> Dictionary:
	var open := {}
	for script in EditorInterface.get_script_editor().get_open_scripts():
		open[script.resource_path] = true
	var files := EditorInterface.get_file_system_dock()
	for list: ItemList in EditorInterface.get_base_control().find_children("*", "ItemList", true, false):
		if files.is_ancestor_of(list) or not _is_beside_code(list):
			continue
		for index in list.item_count:
			open[list.get_item_tooltip(index)] = true
	for path: String in open.keys():
		# Built into a scene, or a visual shader, or no path at all.
		if not path.begins_with("res://") or path.contains("::") or path.get_extension() in ["tres", "res"] or not FileAccess.file_exists(path):
			open.erase(path)
	return open


static func _is_beside_code(list: ItemList) -> bool:
	var parent := list.get_parent()
	while parent and not parent is HSplitContainer:
		parent = parent.get_parent()
	return parent != null and not parent.find_children("*", "CodeEdit", true, false).is_empty()


static func _read(path: String) -> String:
	return FileAccess.get_file_as_string(path).replace("\r\n", "\n") if FileAccess.file_exists(path) else ""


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
