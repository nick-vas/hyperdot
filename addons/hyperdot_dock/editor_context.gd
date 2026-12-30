@tool
extends RefCounted
## What is open in the editor: the scene, the selected nodes and the script. From Agent Dock by raising-heart.


## For Claude, at the end of a message.
static func block(main_screen: String) -> String:
	var lines := PackedStringArray(["Project folder: " + ProjectSettings.globalize_path("res://")])
	if EditorInterface.is_playing_scene():
		lines.append("The user is running the game from the editor right now: " + EditorInterface.get_playing_scene())
	if main_screen != "":
		lines.append("Active editor screen: " + main_screen)
	var root := EditorInterface.get_edited_scene_root()
	if root:
		lines.append("Open scene: %s (root node \"%s\", %s)" % [root.scene_file_path, root.name, root.get_class()])
		var names := PackedStringArray()
		for node in EditorInterface.get_selection().get_selected_nodes().slice(0, 20):
			names.append("%s (%s)" % [root.get_path_to(node), node.get_class()])
		if names:
			lines.append("Selected nodes: " + ", ".join(names))
	var script := EditorInterface.get_script_editor().get_current_script()
	if script and script.resource_path != "":
		var code := _code()
		lines.append("Script open in the script editor: %s%s" % [script.resource_path, ", cursor on line %d" % (code.get_caret_line() + 1) if code else ""])
		if code and code.get_selected_text() != "":
			lines.append("Selected code:\n```\n%s\n```" % code.get_selected_text().left(4000))
	return "<godot_editor_context>\n%s\n</godot_editor_context>" % "\n".join(lines)


## The same for the user, in a few words.
static func summary() -> String:
	var parts := PackedStringArray()
	var root := EditorInterface.get_edited_scene_root()
	if root:
		parts.append(root.scene_file_path.get_file())
		var selected := EditorInterface.get_selection().get_selected_nodes()
		if selected.size() == 1:
			parts.append(selected[0].name)
		elif selected.size() > 1:
			parts.append("%d nodes" % selected.size())
	var script := EditorInterface.get_script_editor().get_current_script()
	if script and script.resource_path != "":
		var code := _code()
		parts.append(script.resource_path.get_file() + (":%d" % (code.get_caret_line() + 1) if code else ""))
	return " · ".join(parts) if parts else "no scene or script open"


static func _code() -> TextEdit:
	var editor := EditorInterface.get_script_editor().get_current_editor()
	return editor.get_base_editor() as TextEdit if editor else null
