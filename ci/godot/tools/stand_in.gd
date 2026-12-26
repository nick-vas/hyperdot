# A current_scene for the checks that load no scene (validate.gd, glyphs.gd), loaded from beside them. Godot loads no main scene
# for a script started with -s, so current_scene is null in the autoloads' _ready, which it never is when the game starts: an
# autoload that read its path there printed an error the game itself never prints, and a game then hung on quitting (#615).
# The stand-in is an empty node with the main scene's path, gone from the first frame on.
# Only for a check that no autoload's error fails: the stand-in has neither the main scene's type nor its script and children, so
# an autoload that checks for null and then uses one of those prints an error that it does not print without a stand-in.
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
