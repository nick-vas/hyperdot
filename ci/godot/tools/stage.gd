# What bench.gd, mix.gd and shot.gd share (#472), loaded from beside them: which scene the game is in, and the window of a
# project that starts fullscreen or maximized.
#
# "The scene asked for" is that node for as long as it is in the tree, wherever the game moves it (Godot clears current_scene
# when a pixel-art shell puts the level in a SubViewport), or another copy of the same scene file that a hand-written scene
# switcher added without setting current_scene. Otherwise it is current_scene, or none.
extends RefCounted

# How far below the root a copy is looked for (root, shell, container, viewport, level), and how often while there is none.
const DEPTH := 5
const LOOK_INTERVAL_USEC := 100000
# Between two scenes there is none for a frame or two: those count for the scene before.
const GAP_FRAMES := 2

# The scene asked for, by name; the scene the last look() found and whether its root is a Control ("" when there is none);
# and when the scene asked for was first gone (usec, -1: never).
var asked := ""
var name := ""
var ui := false
var replaced_at := -1
# True once the game has been without a scene for longer than a change of scene takes.
var gone := false

var _tree: SceneTree
var _level: Node
var _seen: Node
var _gap := 0
var _gap_start := 0
var _next_look := 0


func start(tree: SceneTree, scene: Node, asked_name: String) -> void:
	_tree = tree
	_level = scene
	asked = asked_name


# Call once a frame. Returns the scene the game is in: its file, its node's name when it was made in code, "" for none.
func look() -> String:
	var now := _find()
	if now == null:
		if _gap == 0:
			_gap_start = Time.get_ticks_usec()
		_gap += 1
		if _gap > GAP_FRAMES:
			gone = true
			name = ""
			ui = false
			_seen = null
			if replaced_at < 0:
				replaced_at = _gap_start
		return name
	_gap = 0
	gone = false
	if not is_instance_valid(_seen) or now != _seen:
		_seen = now
		name = scene_name(now)
		ui = now is Control
		if name != asked and replaced_at < 0:
			replaced_at = Time.get_ticks_usec()
	return name


func _find() -> Node:
	if is_instance_valid(_level) and _level.is_inside_tree():
		return _level
	var current := _tree.current_scene
	if is_instance_valid(current):
		return current
	if Time.get_ticks_usec() >= _next_look:
		_next_look = Time.get_ticks_usec() + LOOK_INTERVAL_USEC
		_level = _copy_below(_tree.root)
		return _level
	return null


# The nearest node made from the scene file asked for.
func _copy_below(from: Node) -> Node:
	var row: Array[Node] = [from]
	for depth in DEPTH:
		var next: Array[Node] = []
		for node in row:
			for child in node.get_children():
				if child.scene_file_path == asked and not child.is_queued_for_deletion():
					return child
				next.append(child)
		row = next
	return null


# A scene by its file, or by its node's name when it was built in code.
static func scene_name(node: Node) -> String:
	return node.scene_file_path if node.scene_file_path != "" else "%s (%s, made in code)" % [node.name, node.get_class()]


# A project whose own setting is fullscreen or maximized ignores --resolution: gives its window the size asked for. Only while the
# window is still as the setting has it, so a mode or size the game's code set stays and is reported: in that mode, or as large as
# the screen (with --resolution, Godot 4.8 calls an exclusive fullscreen window windowed on Linux). Returns whether it did.
static func use_window(window: Window, size: Vector2i) -> bool:
	var own := int(ProjectSettings.get_setting("display/window/size/mode", 0))
	if own < Window.MODE_MAXIMIZED or size == Vector2i.ZERO or window.size == size:
		return false
	if window.mode != own and window.size != DisplayServer.screen_get_size(window.current_screen):
		return false
	window.mode = Window.MODE_WINDOWED
	window.size = size
	return true
