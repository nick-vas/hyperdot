# Runs the game as Godot runs it, and prints "@@run done" in its last frame, or "@@run done early <frame>" as it quits before that (run_marker.gd, #471),
# so the kit can stop a game whose shutdown blocks (an autoload joining a thread that never ends, in _exit_tree) a short
# grace after its run, instead of waiting for the time limit:
#   HYPERDOT_RUN_FRAMES=<frames> godot --path <project> --quit-after <frames> -s <this file> [scene] [-- game args]
# With a scene on the command line Godot loads it itself; without one this loads the main scene before the tree starts,
# as Godot does (autoloads first, current_scene set before any _ready). Godot keeps --quit-after to itself, so the frame
# count comes by environment, which leaves the game's own arguments untouched. Godot calls _finalize only after every
# node has left the tree, so a done line there would come too late.
extends SceneTree

const HyperdotRunMarker: GDScript = preload("run_marker.gd")


func _initialize() -> void:
	@warning_ignore("unsafe_method_access")
	var _marker: Node = HyperdotRunMarker.new().watch(root)
	if current_scene == null:
		var path: String = str(ProjectSettings.get_setting("application/run/main_scene", ""))
		var packed: PackedScene = load(path) as PackedScene if path != "" else null
		if packed == null:
			printerr("@@run error the project's main scene '%s' cannot be loaded" % path)
			quit(1)
			return
		var scene: Node = packed.instantiate()
		root.add_child(scene)
		current_scene = scene
