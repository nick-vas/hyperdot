# Runs the game as Godot runs it, and prints "@@run done" in its last frame (#471), so the kit can stop a game whose
# shutdown blocks (an autoload joining a thread that never ends, in _exit_tree) a short grace after its run, instead of
# waiting for the time limit:
#   HYPERDOT_RUN_FRAMES=<frames> godot --path <project> --quit-after <frames> -s <this file> [scene] [-- game args]
# With a scene on the command line Godot loads it itself; without one this loads the main scene before the tree starts,
# as Godot does (autoloads first, current_scene set before any _ready). Godot keeps --quit-after to itself, so the frame
# count comes by environment, which leaves the game's own arguments untouched. Godot calls _finalize only after every
# node has left the tree, so a done line there would come too late.
# With HYPERDOT_RUN_RENDERER set it also prints "@@run renderer <method> <method>": the renderer
# Godot draws with, and the one the project asks for on this platform, overrides included (clip records both).
extends SceneTree

var _last := -1


func _initialize() -> void:
	var frames := OS.get_environment("HYPERDOT_RUN_FRAMES")
	if frames.is_valid_int() and int(frames) > 0:
		_last = int(frames) - 1
	if OS.get_environment("HYPERDOT_RUN_RENDERER") != "":
		print("@@run renderer %s %s" % [RenderingServer.get_current_rendering_method(), ProjectSettings.get_setting_with_override("rendering/renderer/rendering_method")])
	if current_scene == null:
		var path := str(ProjectSettings.get_setting("application/run/main_scene", ""))
		var packed := load(path) as PackedScene if path != "" else null
		if packed == null:
			printerr("@@run error the project's main scene '%s' cannot be loaded" % path)
			print("@@run done")
			quit(1)
			return
		var scene := packed.instantiate()
		root.add_child(scene)
		current_scene = scene


# Called before the nodes' own _process in each frame: the done line comes out as the last frame starts, and the kit's
# grace leaves it far more than a frame to finish.
func _process(_delta: float) -> bool:
	if _last >= 0 and Engine.get_process_frames() >= _last:
		print("@@run done")
		_last = -1
	return false
