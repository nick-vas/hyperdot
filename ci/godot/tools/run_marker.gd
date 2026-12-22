# Prints "@@run done" once a run of the game has nothing left to do (#471, #495): in its last frame (HYPERDOT_RUN_FRAMES), or
# when the game quits before that. Godot takes the nodes under the root out in the opposite order they were added, so this
# one, always added last, leaves before any autoload or scene whose _exit_tree blocks. An internal node: the game does not
# see it in get_children().
extends Node

var _last := -1
var _moving := false
var _done := false


func _init() -> void:
	name = "HyperdotRunMarker"
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -2147483648
	var frames := OS.get_environment("HYPERDOT_RUN_FRAMES")
	if frames.is_valid_int() and int(frames) > 0:
		_last = int(frames) - 1


# Adds the marker to a tree's root; before the tree starts too.
func watch(root: Window) -> void:
	root.add_child(self, false, Node.INTERNAL_MODE_BACK)
	root.child_entered_tree.connect(_on_child_entered)


func _on_child_entered(node: Node) -> void:
	if node != self and not _moving:
		_moving = true
		_add_last.call_deferred()


func _add_last() -> void:
	var root := get_parent()
	root.remove_child(self)
	root.add_child(self, false, Node.INTERNAL_MODE_BACK)
	_moving = false


# The last frame's line comes out as that frame starts: the kit's grace leaves it far more than a frame to finish.
func _process(_delta: float) -> void:
	if _last >= 0 and Engine.get_process_frames() >= _last:
		_print_done()


func _exit_tree() -> void:
	if not _moving:
		_print_done()


func _print_done() -> void:
	if not _done:
		_done = true
		print("@@run done")
