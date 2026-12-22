# Prints a run's done line (#471, #495) once the game has nothing left to do: "@@run done" in its last frame
# (HYPERDOT_RUN_FRAMES), or "@@run done early <frame>" as it quits before that. Godot takes the nodes under the root out in the
# opposite order they were added, so this one, always added last, leaves before any autoload or scene whose _exit_tree blocks.
# The game must not notice it: an internal node, added with the root's and the tree's signals blocked, so that nothing that
# watches them for scenes, or keeps itself last too, reacts. Fully typed, with no result dropped: a project may treat GDScript's
# warnings as errors.
# With HYPERDOT_RUN_RENDERER set it first prints "@@run renderer <method> <method>": the renderer
# Godot draws with, and the one the project asks for on this platform, overrides included (clip records both).
extends Node

var _root: Window
var _last: int = -1
var _moving: bool = false
var _freed: bool = false
var _done: bool = false


func _init() -> void:
	name = "HyperdotRunMarker"
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -2147483648
	var frames: String = OS.get_environment("HYPERDOT_RUN_FRAMES")
	if frames.is_valid_int() and int(frames) > 0:
		_last = int(frames) - 1


# Adds the marker to a tree's root, once the tree has started. Returns it, for a member initializer.
func watch(root: Window) -> Node:
	_root = root
	if OS.get_environment("HYPERDOT_RUN_RENDERER") != "":
		var wanted: String = str(ProjectSettings.get_setting_with_override("rendering/renderer/rendering_method"))
		print("@@run renderer %s %s" % [RenderingServer.get_current_rendering_method(), wanted])
	if root.is_inside_tree():
		_start()
	else:
		var _error: int = root.tree_entered.connect(_start, CONNECT_ONE_SHOT)
	return self


func _start() -> void:
	_add_last()
	var _error: int = _root.child_entered_tree.connect(_on_child_entered)


func _on_child_entered(_node: Node) -> void:
	if not _moving:
		_moving = true
		_add_last.call_deferred()


func _add_last() -> void:
	_moving = true
	var tree: SceneTree = _root.get_tree()
	var parent: Node = get_parent()
	# A game that took the marker out of the root, or freed it, keeps it out.
	if tree != null and not is_queued_for_deletion() and (parent == _root or not _done):
		var root_blocked: bool = _root.is_blocking_signals()
		var tree_blocked: bool = tree.is_blocking_signals()
		_root.set_block_signals(true)
		tree.set_block_signals(true)
		if parent != null:
			parent.remove_child(self)
		_root.add_child(self, false, Node.INTERNAL_MODE_BACK)
		_root.set_block_signals(root_blocked)
		tree.set_block_signals(tree_blocked)
	_moving = false


# The last frame's line comes out as that frame starts: the kit's grace leaves it far more than a frame to finish.
func _process(_delta: float) -> void:
	if _last >= 0 and Engine.get_process_frames() >= _last:
		_print_done("@@run done")


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_freed = true


# Godot has counted the frame that quit by now. On quitting Godot takes a node out before it frees it; a game that frees the root's children does it the other way round.
func _exit_tree() -> void:
	if not _moving and not _freed and not is_queued_for_deletion():
		_print_done("@@run done early %d" % maxi(0, Engine.get_process_frames() - 1))


func _print_done(line: String) -> void:
	if not _done:
		_done = true
		print(line)
