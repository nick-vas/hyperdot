# Plays every *.flow.json in the project against the real scene tree, headless. Run by the "flows" runner:
#   godot --headless --path <project> -s <this file> -- [name filter]
# A flow is a scene plus steps (press, action, hold, resize, wait, assert...). Each flow is wrapped in marker lines; the
# runner attributes any ERROR printed in between to that flow. The format is in .agents/skills/ui-flows/SKILL.md.
extends SceneTree

const SKIP_DIRS := ["res://addons", "res://.godot"]
const FRAME_LIMIT := 3600
# Godot's largest texture side; a window bigger than this cannot be drawn anyway.
const MAX_SIZE := 16384
# What an autoload names its reset method: GDScript style, and C# style.
const RESET_METHODS := ["hyperdot_reset_flow_state", "HyperdotResetFlowState"]
const SIZE_HINT := "resize needs [width, height] in pixels, whole numbers from 1 to %d" % MAX_SIZE

var _failure := ""
var _scene: Node
# Actions pressed by a hold step and not yet released, in the order they were held.
var _held: Array[String] = []
# Whether a press step moved the mouse, which is put back at (0, 0), where it is headless, after the flow.
var _mouse_moved := false
# The children of the root window when the first flow starts (the autoloads): whatever a flow adds there later is its own.
var _baseline: Array[Node] = []
# Engine.max_physics_steps_per_frame before the run, put back at the end.
var _physics_steps := 8


func _initialize() -> void:
	var filter := ""
	var user_args := OS.get_cmdline_user_args()
	if user_args.size() > 0:
		filter = user_args[0]
	# The engine sizes the root window during its first frame, which would undo the first flow's start size.
	await process_frame
	_baseline = root.get_children()
	_physics_steps = Engine.max_physics_steps_per_frame
	# The first flow starts from the state the game starts in, not from what its autoloads were left with by their own _ready.
	await _reset_autoloads("")
	var files: Array[String] = []
	_collect("res://", files)
	files.sort()
	var ran := 0
	for path in files:
		if filter != "" and not path.contains(filter):
			continue
		ran += 1
		print("@@flow begin %s" % path)
		await _run_flow(path)
		print("@@flow end %s %s" % [path, _failure if _failure else "ok"])
	Engine.max_physics_steps_per_frame = _physics_steps
	print("@@flow done %d" % ran)
	quit(0)


func _collect(dir: String, files: Array[String]) -> void:
	if dir in SKIP_DIRS or FileAccess.file_exists(dir.path_join(".gdignore")):
		return
	for sub in DirAccess.get_directories_at(dir):
		if not sub.begins_with("."):
			_collect(dir.path_join(sub), files)
	for file in DirAccess.get_files_at(dir):
		if file.ends_with(".flow.json"):
			files.append(dir.path_join(file))


func _run_flow(path: String) -> void:
	_failure = ""
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		_failure = "not a JSON object"
		return
	var flow: Dictionary = parsed
	var scene_path: String = str(flow.get("scene", ""))
	if scene_path == "":
		_failure = "missing \"scene\""
		return
	var packed := load(scene_path) as PackedScene
	if packed == null:
		_failure = "cannot load %s" % scene_path
		return
	# A fixed seed makes randomness repeatable, so a flow is a test and not a gamble.
	seed(int(flow.get("seed", 0)))
	# Headless Godot opens a 64x64 window; start each flow at the size the game opens at, and undo the last flow's resize.
	root.size = _project_size()
	_held.clear()
	_scene = packed.instantiate()
	root.add_child(_scene)
	current_scene = _scene
	await process_frame
	# Input sent by a step is handled once per drawn frame, before that frame's physics ticks. A machine that falls behind
	# runs several physics ticks in one drawn frame, so "wait 4" could end inside the frame the input was sent in and the
	# next assert read the game from before it. One physics tick per drawn frame makes every awaited physics frame also
	# let a drawn frame pass. Set after the scene's _ready, so a game that sets its own value is overridden for the run.
	Engine.max_physics_steps_per_frame = 1

	var steps: Array = flow.get("steps", [])
	if not steps.any(func(step: Variant) -> bool: return step is Dictionary and (step.has("assert") or step.has("wait_until"))):
		print("@@flow warn %s no assert or wait_until step: it passes whatever the game does" % path)
	for i in steps.size():
		var step: Variant = steps[i]
		if typeof(step) != TYPE_DICTIONARY:
			_failure = "step %d is not an object" % (i + 1)
			break
		var problem: String = await _step(step)
		if problem != "":
			_failure = "step %d (%s): %s" % [i + 1, JSON.stringify(step), problem]
			break

	# An action left held would leak into what the flow asserted (and, unreleased, hide a missing release in the game).
	if _failure == "" and not _held.is_empty():
		_failure = "the flow ended with %s still held (add { \"release\": \"%s\" })" % [", ".join(_held), _held[0]]
	_held.clear()
	for action in InputMap.get_actions():
		Input.action_release(action)
	_scene.queue_free()
	await process_frame
	_scene = null
	if _mouse_moved:
		_move_mouse(Vector2.ZERO)
		_mouse_moved = false
	await _reset_state(path)


# Flows share one process, so what one leaves behind would reach the next: a paused tree (the next flow's input never
# arrives), a time scale, nodes the game added to the root window (a toast, a popup layer), the state an autoload holds
# (a run's relics, a saved entry). After each flow the tree is unpaused, the time scale is back to 1, the nodes added to the
# root are freed and every autoload that has a hyperdot_reset_flow_state() method is asked to reset itself; a note says
# what was found. An autoload without that method keeps its state: a flow that changes it puts it back itself.
func _reset_state(path: String) -> void:
	var found: Array[String] = []
	found.append_array(_reset_autoload_state())
	if paused:
		found.append("left the tree paused (unpaused)")
		paused = false
	if not is_equal_approx(Engine.time_scale, 1.0):
		found.append("left Engine.time_scale at %s (set back to 1)" % Engine.time_scale)
		Engine.time_scale = 1.0
	for child in root.get_children():
		if child in _baseline:
			continue
		found.append("left %s in the root window (freed)" % child.name)
		child.queue_free()
	if not found.is_empty():
		print("@@flow note %s %s" % [path, "; ".join(found)])
		await process_frame


# Calls hyperdot_reset_flow_state() (a C# autoload names it HyperdotResetFlowState: Godot calls a C# method by the name it is written
# with) on every autoload (a child of the root window at the start) that has it. The method puts the autoload's state back to what a
# new game starts with and may return a String saying what it found dirty (shown in the note); a method that returns nothing resets
# silently. Returns the notes.
func _reset_autoload_state() -> Array[String]:
	var notes: Array[String] = []
	for autoload in _baseline:
		if not is_instance_valid(autoload):
			continue
		var method := ""
		for name in RESET_METHODS:
			if autoload.has_method(name):
				method = name
				break
		if method == "":
			continue
		var said: Variant = autoload.call(method)
		if typeof(said) == TYPE_STRING and said != "":
			notes.append("%s: %s" % [autoload.name, said])
	return notes


# The reset before the first flow: the same call, with the notes printed against no flow.
func _reset_autoloads(path: String) -> void:
	var notes := _reset_autoload_state()
	if not notes.is_empty():
		print("@@flow note %s %s" % [path if path != "" else "(before the first flow)", "; ".join(notes)])


# Returns "" when the step passed, else the reason it failed.
func _step(step: Dictionary) -> String:
	if step.has("wait"):
		for _n in int(step["wait"]):
			await physics_frame
		return ""
	if step.has("press"):
		var node := _node(str(step["press"]))
		if node == null:
			return "no node %s" % step["press"]
		if not node is BaseButton:
			return "%s is not a button" % step["press"]
		var force: Variant = step.get("force", false)
		if typeof(force) != TYPE_BOOL:
			return "force is true or false, not %s" % JSON.stringify(force)
		if force:
			(node as BaseButton).pressed.emit()
		else:
			var problem := _click(node as BaseButton, str(step["press"]))
			if problem != "":
				return problem
		await process_frame
		return ""
	if step.has("action"):
		var action := str(step["action"])
		if not InputMap.has_action(action):
			return "no input action %s (see Project Settings > Input Map)" % action
		if action in _held:
			return "%s is held by a hold step; release it first" % action
		_send_action(action, true, float(step.get("strength", 1.0)))
		for _n in maxi(int(step.get("hold", 1)), 1):
			await physics_frame
		_send_action(action, false)
		await physics_frame
		return ""
	if step.has("hold"):
		if typeof(step["hold"]) != TYPE_STRING:
			return "hold needs an input action name (to hold for N frames, use { \"action\": \"name\", \"hold\": N })"
		var action := str(step["hold"])
		if not InputMap.has_action(action):
			return "no input action %s (see Project Settings > Input Map)" % action
		if action in _held:
			return "%s is already held" % action
		_send_action(action, true, float(step.get("strength", 1.0)))
		_held.append(action)
		await physics_frame
		return ""
	if step.has("release"):
		var action := str(step["release"])
		if not InputMap.has_action(action):
			return "no input action %s (see Project Settings > Input Map)" % action
		if not action in _held:
			return "%s is not held (hold it first with { \"hold\": \"%s\" })" % [action, action]
		_send_action(action, false)
		_held.erase(action)
		await physics_frame
		return ""
	if step.has("resize"):
		var size := _size(step["resize"])
		if size == Vector2i.ZERO:
			return "%s, got %s" % [SIZE_HINT, JSON.stringify(step["resize"])]
		# Setting the root Window's size takes the path an OS resize takes (stretch, size_changed, Controls' resized).
		# DisplayServer.window_set_size does nothing headless, and under X11 the root did not hear of it either.
		root.size = size
		await process_frame
		return ""
	if step.has("set"):
		var target := _node(str(step["set"]))
		if target == null:
			return "no node %s" % step["set"]
		var prop := str(step.get("prop", ""))
		if prop == "":
			return "set needs a prop"
		# Looked for again after the write: metadata, a dictionary key and a shader parameter exist only once they are set.
		var missing := _missing_property(target, prop)
		target.set_indexed(NodePath(prop), step.get("value"))
		return missing if missing != "" and _missing_property(target, prop) != "" else ""
	if step.has("call"):
		var callee := _node(str(step["call"]))
		if callee == null:
			return "no node %s" % step["call"]
		var method := str(step.get("method", ""))
		if not callee.has_method(method):
			return "%s has no method %s" % [step["call"], method]
		callee.callv(method, step.get("args", []))
		await process_frame
		return ""
	if step.has("assert"):
		return _check(step["assert"])
	if step.has("wait_until"):
		var limit := mini(int(step.get("timeout", 300)), FRAME_LIMIT)
		for _n in limit:
			if _check(step["wait_until"]) == "":
				return ""
			await physics_frame
		return "condition not met after %d frames: %s" % [limit, _check(step["wait_until"])]
	return "unknown step (use wait, press, action, hold, release, resize, set, call, assert, wait_until)"


# Clicks the middle of a button as a player's mouse would, so what a player cannot press fails: a button that is hidden, disabled,
# off the window or under something else. Returns "" when the button's own pressed signal fired, else the reason.
func _click(button: BaseButton, path: String) -> String:
	if not button.is_visible_in_tree():
		return "%s is hidden%s; a player cannot press it" % [path, _hidden_by(button)]
	if button.disabled:
		return "%s is disabled; a player cannot press it" % path
	if button.size.x <= 0 or button.size.y <= 0:
		return "%s has no area to click (its size is %s)" % [path, button.size]
	var point: Variant = _window_point(button, button.size / 2.0)
	if point == null:
		return "%s is in a SubViewport without a SubViewportContainer, which no click reaches (\"force\": true emits pressed)" % path
	var at: Vector2 = point
	if not Rect2(Vector2.ZERO, Vector2(root.size)).has_point(at):
		return "the middle of %s is at %s, outside the %d x %d window; scroll or lay it out into view first" % [path, at.round(), root.size.x, root.size.y]
	# An array, because a lambda gets a copy of a plain local. The press may free the button or change the scene.
	var fired := []
	var note := func() -> void: fired.append(true)
	button.pressed.connect(note)
	_move_mouse(at)
	if button is TextureButton and (button as TextureButton).texture_click_mask != null:
		at = _point_in_mask(button as TextureButton, at)
	var taker := _over(button, at)
	# A button may take another mouse button than the left one (button_mask).
	var index := MOUSE_BUTTON_LEFT
	for other: MouseButton in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
		if button.button_mask & (1 << (other - 1)):
			index = other
			break
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = index
		event.button_mask = (1 << (index - 1)) if down else 0
		event.pressed = down
		event.position = at
		event.global_position = at
		Input.parse_input_event(event)
	# Handled now, not at the next drawn frame: the step after this one reads what the press did.
	Input.flush_buffered_events()
	if is_instance_valid(button) and button.pressed.is_connected(note):
		button.pressed.disconnect(note)
	if not fired.is_empty():
		return ""
	if not is_instance_valid(button) or not button.is_inside_tree():
		return "%s left the tree during the click, before it was pressed" % path
	if not button.can_process():
		return "%s did not take the click: %s" % [path, "the tree is paused and its process_mode does not run then" if paused else "its process_mode, or a parent's, is Disabled"]
	if taker != "":
		return "%s did not take the click: %s is over it at %s" % [path, taker, at.round()]
	if button.mouse_filter == Control.MOUSE_FILTER_IGNORE:
		return "%s did not take the click: its mouse_filter is Ignore" % path
	return "%s did not take the click at %s: a parent clips it there (scroll it into view) or an _input handler took it" % [path, at.round()]


func _move_mouse(at: Vector2) -> void:
	var move := InputEventMouseMotion.new()
	move.position = at
	move.global_position = at
	Input.parse_input_event(move)
	Input.flush_buffered_events()
	_mouse_moved = true


# A click mask may leave the button's middle out: the point of a 9 x 9 grid nearest the middle that the button takes, with the mouse
# left on it, else the middle.
func _point_in_mask(button: TextureButton, middle: Vector2) -> Vector2:
	var points: Array[Vector2] = [Vector2(0.5, 0.5)]
	for x in 9:
		for y in 9:
			points.append(Vector2(x + 0.5, y + 0.5) / 9.0)
	points.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.distance_squared_to(Vector2(0.5, 0.5)) < b.distance_squared_to(Vector2(0.5, 0.5)))
	for part in points:
		var at: Vector2 = _window_point(button, button.size * part)
		_move_mouse(at)
		if button.get_viewport().gui_get_hovered_control() == button:
			return at
	_move_mouse(middle)
	return middle


# A point of a Control in the root window's pixels, where a mouse event needs it: through the stretch transform, and out of
# every SubViewportContainer and embedded Window it is in. Null in a SubViewport no container shows.
func _window_point(control: Control, local: Vector2) -> Variant:
	var at := control.get_global_transform_with_canvas() * local
	var viewport := control.get_viewport()
	while viewport != root:
		at = viewport.get_final_transform() * at
		if viewport is Window:
			at += Vector2((viewport as Window).position)
		else:
			var container := viewport.get_parent() as SubViewportContainer
			if container == null:
				return null
			if container.stretch:
				at *= container.stretch_shrink
			at = container.get_global_transform_with_canvas() * at
		viewport = _shown_in(viewport)
	return root.get_final_transform() * at


# The viewport that draws this one: a SubViewport's container's, and for a Window the nearest one above that embeds windows (a dialog
# inside a dialog is drawn by the root, not by its parent).
func _shown_in(viewport: Viewport) -> Viewport:
	var above := viewport.get_parent().get_viewport()
	while viewport is Window and above != root and not above.gui_embed_subwindows:
		above = above.get_parent().get_viewport()
	return above


# What lies over the button at a point of the window, "" when the mouse is on the button or on nothing that can be named: an open
# window that blocks it, or the Control hovered in any of the viewports the button is shown through, a child of its own included.
func _over(button: BaseButton, at: Vector2) -> String:
	var chain: Array[Viewport] = [button.get_viewport()]
	while chain[0] != root:
		chain.push_front(_shown_in(chain[0]))
	var spot := root.get_final_transform().affine_inverse() * at
	var windows := root.get_embedded_subwindows()
	windows.reverse()
	for window in windows:
		if window in chain:
			break
		if window.visible and (window.exclusive or window.popup_window or Rect2(window.position, window.size).has_point(spot)):
			return "the window %s" % _name_of(window)
	for viewport in chain:
		var hovered := viewport.gui_get_hovered_control()
		if hovered != null and hovered != button and not (hovered is SubViewportContainer and hovered.is_ancestor_of(button)):
			return _name_of(hovered)
	return ""

# " (Panel is not visible)" for the nearest hidden parent, "" when it is the node itself.
func _hidden_by(node: Node) -> String:
	var parent := node
	while parent != null and parent != root:
		if (parent is CanvasItem or parent is CanvasLayer or parent is Window) and not parent.get("visible"):
			return "" if parent == node else " (%s is not visible)" % _name_of(parent)
		parent = parent.get_parent()
	return ""


# A node's path as a flow writes it: from the scene root, or absolute outside the scene.
func _name_of(node: Node) -> String:
	if node == _scene:
		return "the scene root"
	return str(_scene.get_path_to(node)) if is_instance_valid(_scene) and _scene.is_ancestor_of(node) else str(node.get_path())


# An InputEventAction reaches _input and _unhandled_input as well as Input.is_action_pressed, as a device's would.
func _send_action(action: String, pressed: bool, strength := 1.0) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = pressed
	event.strength = strength
	Input.parse_input_event(event)


# [width, height] as whole numbers from 1 to MAX_SIZE, else Vector2i.ZERO.
func _size(value: Variant) -> Vector2i:
	if typeof(value) != TYPE_ARRAY or (value as Array).size() != 2:
		return Vector2i.ZERO
	var sides: Array[int] = []
	for side: Variant in value:
		if typeof(side) != TYPE_INT and typeof(side) != TYPE_FLOAT:
			return Vector2i.ZERO
		if float(side) != floorf(float(side)) or float(side) < 1 or float(side) > MAX_SIZE:
			return Vector2i.ZERO
		sides.append(int(side))
	return Vector2i(sides[0], sides[1])


# The window size the game opens at: the override when set, else the viewport size (Godot's own rule).
func _project_size() -> Vector2i:
	var width := int(ProjectSettings.get_setting("display/window/size/window_width_override", 0))
	var height := int(ProjectSettings.get_setting("display/window/size/window_height_override", 0))
	if width <= 0:
		width = int(ProjectSettings.get_setting("display/window/size/viewport_width", 1152))
	if height <= 0:
		height = int(ProjectSettings.get_setting("display/window/size/viewport_height", 648))
	return Vector2i(width, height)


func _node(path: String) -> Node:
	if path == "" or path == ".":
		return _scene
	if path.begins_with("/"):
		return root.get_node_or_null(path)
	return _scene.get_node_or_null(path)


# Condition: { node, [prop], equals | not_equals | gt | ge | lt | le | contains | exists }
func _check(cond: Variant) -> String:
	if typeof(cond) != TYPE_DICTIONARY:
		return "condition must be an object"
	var node := _node(str(cond.get("node", ".")))
	if cond.has("exists"):
		var found := node != null
		if not found and not bool(cond["exists"]):
			# A mistyped path is missing too: the node may be gone, its parent may not.
			var parent := str(cond.get("node", ".")).get_base_dir()
			if parent != "" and parent != "/" and _node(parent) == null:
				return "%s is missing, and so is its parent %s: check the path, or assert that the parent does not exist" % [cond.get("node", "."), parent]
		return "" if found == bool(cond["exists"]) else "node %s %s" % [cond.get("node", "."), "is missing" if not found else "exists"]
	if node == null:
		return "no node %s" % cond.get("node", ".")
	var prop := str(cond.get("prop", ""))
	if prop == "":
		return "condition needs a prop"
	var missing := _missing_property(node, prop)
	if missing != "":
		return missing
	var actual: Variant = node.get_indexed(NodePath(prop))
	for op in ["equals", "not_equals", "gt", "ge", "lt", "le", "contains"]:
		if not cond.has(op):
			continue
		var expected: Variant = cond[op]
		var ok := false
		match op:
			"equals": ok = _same(actual, expected)
			"not_equals": ok = not _same(actual, expected)
			"gt": ok = actual > expected
			"ge": ok = actual >= expected
			"lt": ok = actual < expected
			"le": ok = actual <= expected
			"contains": ok = str(expected) in str(actual)
		return "" if ok else "%s.%s is %s, expected %s %s" % [cond.get("node", "."), prop, str(actual), op, str(expected)]
	return "condition has no operator (equals, not_equals, gt, ge, lt, le, contains, exists)"


# get_indexed gives null, and set_indexed does nothing, for a property that does not exist: the reason when any part of prop
# ("health", "position:x", "stats:hp") is missing, else "". `in` also sees C# members that are not exported.
func _missing_property(node: Node, prop: String) -> String:
	var path := NodePath(prop).get_as_property_path()
	var value: Variant = node
	var so_far := ""
	for i in path.get_subname_count():
		var part := str(path.get_subname(i))
		var owner := so_far if so_far != "" else str(node.name)
		if value == null:
			return "%s is null, so it has no %s" % [owner, part]
		var listed := value is Object or value is Dictionary
		if listed and not part in value:
			return "%s has no property %s" % [owner, part]
		so_far = part if so_far == "" else "%s:%s" % [so_far, part]
		value = node.get_indexed(NodePath(so_far))
		# A member of a built-in type (a Vector2's x) is never null.
		if value == null and not listed:
			return "%s has no member %s" % [owner, part]
	return ""

# JSON numbers arrive as floats, so compare numbers by value.
func _same(a: Variant, b: Variant) -> bool:
	if (typeof(a) == TYPE_INT or typeof(a) == TYPE_FLOAT) and (typeof(b) == TYPE_INT or typeof(b) == TYPE_FLOAT):
		return is_equal_approx(float(a), float(b))
	return str(a) == str(b)
