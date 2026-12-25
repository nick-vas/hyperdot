# A current_scene for the tools Godot starts with -s, loaded from beside them. Godot loads no main scene for such a script, so
# current_scene is null in the autoloads' _ready, which it never is when the game starts: an autoload that reads it there
# printed an error the game itself never prints (#615). The stand-in is an empty node with the main scene's path. It is gone
# from the first frame on, when every autoload is ready, so the tools find the tree as they did without it.
extends RefCounted


# Call at the start of _initialize, before the tree starts.
static func add(tree: SceneTree) -> void:
	if tree.current_scene != null:
		return
	var path: String = str(ProjectSettings.get_setting("application/run/main_scene", ""))
	if path.begins_with("uid://"):
		var id: int = ResourceUID.text_to_id(path)
		path = ResourceUID.get_id_path(id) if ResourceUID.has_id(id) else ""
	var scene: Node = Node.new()
	scene.name = "HyperdotStandIn"
	scene.scene_file_path = path
	tree.root.add_child(scene)
	tree.current_scene = scene
	var _connected: int = tree.process_frame.connect(scene.free, CONNECT_ONE_SHOT)
