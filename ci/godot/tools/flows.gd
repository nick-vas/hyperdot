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
# Whether a press moved the mouse during this flow.
var _mouse_moved := false
# The node paths this flow has found so far: "exists": false on one of them is no typo, even when its parent went too.
var _found := {}
# Actions pressed by a hold step and not yet released, in the order they were held.
var _held: Array[String] = []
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
	_found.clear()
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
	if not steps.any(func(step: Variant) -> bool: return typeof(step) == TYPE_DICTIONARY and (step.has("assert") or step.has("wait_until"))):
		print("@@flow unchecked %s" % path)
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
	# Back to where it is headless, so that what the next flow aims or places by the mouse does not depend on this one's clicks.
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
		var button := _node(str(step["press"]))
		if button == null:
			return "no node %s" % step["press"]
		if not button is BaseButton:
			return "%s is not a button" % step["press"]
		var force: Variant = step.get("force", false)
		if typeof(force) != TYPE_BOOL:
			return "force is true or false, not %s" % JSON.stringify(force)
		if force:
			(button as BaseButton).pressed.emit()
			await process_frame
			return ""
		return await _click(button as BaseButton, str(step["press"]))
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
		if str(step.get("prop", "")) == "":
			return "set needs a prop"
		if not step.has("value"):
			return "set needs a value"
		var unknown := _missing_property(target, str(step["prop"]), str(step["set"]), true)
		if unknown != "":
			return unknown
		target.set_indexed(NodePath(str(step["prop"])), step["value"])
		return ""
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


# Clicks the button as a player would, at its centre with the mouse button it takes, so a hidden, disabled, covered or
# scrolled-away button is not pressed, and one that is runs button_down, button_up, its toggle and pressed. Passes only when the
# button emitted pressed; else says why the click did not press it.
func _click(button: BaseButton, path: String) -> String:
	const FORCE := "(\"force\": true emits pressed anyway)"
	# A step before this one may have shown a menu or scrolled a list: containers place their children at the end of the frame.
	await process_frame
	if not is_instance_valid(button):
		return "%s was freed before the click" % path
	if not button.is_visible_in_tree():
		return "%s is hidden%s, so a player cannot press it %s" % [path, _hidden_by(button), FORCE]
	if button.disabled:
		return "%s is disabled, so a player cannot press it %s" % [path, FORCE]
	var index := MOUSE_BUTTON_NONE
	for candidate: MouseButton in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
		if button.button_mask & (1 << (candidate - 1)):
			index = candidate
			break
	if index == MOUSE_BUTTON_NONE:
		return "%s takes no mouse button (its button_mask is %d) %s" % [path, button.button_mask, FORCE]
	if not button.can_process():
		return "%s does not process%s, so a player cannot press it %s" % [path, " while the tree is paused" if paused else "", FORCE]
	var view := button.get_viewport()
	while view != root:
		if view is SubViewport and not view.get_parent() is SubViewportContainer:
			return "%s is in %s, which no SubViewportContainer shows, so the mouse does not reach it %s" % [path, _name_of(view), FORCE]
		view = view.get_parent().get_viewport()
	var clip := _clipped_by(button)
	if clip != null:
		return "%s is scrolled or clipped out of %s, so a player cannot press it: scroll there first (for a ScrollContainer, a set step on scroll_vertical) %s" % [
			path, _name_of(clip), FORCE]
	# The centre in the window's pixels: through the canvas, any SubViewport or dialog it is in, and the window's stretch.
	# (Control.get_screen_transform leaves the root window's stretch out, seen on 4.8.0; the viewport's has it.)
	var to_window := root.get_final_transform() * root.get_screen_transform().affine_inverse() * button.get_viewport().get_screen_transform()
	var at := to_window * button.get_global_transform_with_canvas() * (button.size / 2.0)
	if not Rect2(Vector2.ZERO, root.size).has_point(at):
		return "%s is outside the window (its centre is at %s, the window is %s), so a player cannot press it %s" % [
			path, Vector2i(at), root.size, FORCE]
	var pressed := [false]
	var note := func() -> void: pressed[0] = true
	button.pressed.connect(note)
	# The events are flushed at once instead of at the next drawn frame, so the button cannot move before the click lands.
	_move_mouse(at)
	if button is TextureButton and (button as TextureButton).texture_click_mask != null:
		at = _point_in_mask(button as TextureButton, to_window * button.get_global_transform_with_canvas(), at)
	var why := _why_missed(button)
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = index
		event.button_mask = (1 << (index - 1)) if down else 0
		event.pressed = down
		event.position = at
		event.global_position = at
		Input.parse_input_event(event)
		Input.flush_buffered_events()
	if is_instance_valid(button) and button.pressed.is_connected(note):
		button.pressed.disconnect(note)
	await process_frame
	if pressed[0]:
		return ""
	return "the click at %s did not press %s: %s %s" % [Vector2i(at), path, why, FORCE]


func _move_mouse(at: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	Input.parse_input_event(motion)
	Input.flush_buffered_events()
	_mouse_moved = true


# A click mask may leave the button's centre out: of a 9 x 9 grid, the point nearest the centre that the button takes, with the
# mouse left on it, else the centre.
func _point_in_mask(button: TextureButton, to_window: Transform2D, centre: Vector2) -> Vector2:
	var points: Array[Vector2] = []
	for x in 9:
		for y in 9:
			points.append(Vector2(x - 4, y - 4) / 9.0)
	points.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.length_squared() < b.length_squared())
	for point in points:
		var at := to_window * (button.size * (point + Vector2(0.5, 0.5)))
		_move_mouse(at)
		if button.get_viewport().gui_get_hovered_control() == button:
			return at
	_move_mouse(centre)
	return centre


# The parent that cuts off the button's centre (a ScrollContainer scrolled elsewhere, a panel that clips), or null.
func _clipped_by(button: BaseButton) -> Control:
	var centre := button.get_global_transform_with_canvas() * (button.size / 2.0)
	var node: Node = button.get_parent()
	while node != null and not node is Viewport:
		var box := node as Control
		if box != null and box.clip_contents and not Rect2(Vector2.ZERO, box.size).has_point(box.get_global_transform_with_canvas().affine_inverse() * centre):
			return box
		node = node.get_parent()
	return null


# Why a click at the button's centre may miss it, asked while the mouse is there: the button ignores the mouse, something else is
# under the mouse, or a node handles the click before the interface does.
func _why_missed(button: BaseButton) -> String:
	if button.mouse_filter == Control.MOUSE_FILTER_IGNORE:
		return "its mouse_filter is Ignore"
	if button is TextureButton and (button as TextureButton).texture_click_mask != null and button.get_viewport().gui_get_hovered_control() != button:
		return "its texture_click_mask takes no click, or something is in front of it"
	var over := button.get_viewport().gui_get_hovered_control()
	if over == null:
		over = root.gui_get_hovered_control()
	if over == null:
		return "no control is under the mouse there (a dialog window in front, or gui_disable_input)"
	if over == button or button.is_ancestor_of(over):
		return "a node handled the click before the button (set_input_as_handled in _input), or %s stopped it" % (
			"the button" if over == button else _name_of(over))
	return "%s is in front of it and takes the click (its mouse_filter)" % _name_of(over)


# The node's path from the scene as a flow writes it, the root's own name for the scene itself, an absolute path outside it.
func _name_of(node: Node) -> String:
	# A press that changed the scene freed the flow's own.
	if not is_instance_valid(_scene):
		return str(node.get_path())
	if node == _scene:
		return "the scene's root %s" % node.name
	return str(_scene.get_path_to(node)) if _scene.is_ancestor_of(node) else str(node.get_path())


# " (Pause is not visible)" when a parent hides the button, "" when the button itself is hidden.
func _hidden_by(button: Node) -> String:
	var node := button
	while node != null and node != root:
		if node.get("visible") == false:
			return "" if node == button else " (%s is not visible)" % _name_of(node)
		node = node.get_parent()
	return ""


# "" when the node has the property and every member after it (a:b), else what is missing. get_indexed gives null and set_indexed
# does nothing for a name that is not there, both without an error, so a misspelled one would pass not_equals. "in" also finds the
# C# members that are not exported, which get_property_list leaves out. A set step (to_set) may make a Dictionary key or a metadata entry.
func _missing_property(node: Node, prop: String, path: String, to_set := false) -> String:
	var names := NodePath(prop).get_as_property_path()
	var value: Variant = node
	var walked := ""
	for i in names.get_subname_count():
		var name := str(names.get_subname(i))
		var next: Variant = null
		var found := false
		if typeof(value) == TYPE_OBJECT and is_instance_valid(value):
			found = name in (value as Object)
			next = (value as Object).get(name) if found else null
			# A uniform nobody set yet is not among the material's properties.
			if not found and value is ShaderMaterial and (value as ShaderMaterial).shader != null:
				found = (value as ShaderMaterial).shader.get_shader_uniform_list().any(
					func(uniform: Dictionary) -> bool: return name == "shader_parameter/" + str(uniform["name"]))
		else:
			# A Vector2's x, a Color's r or a Dictionary's key: these have no null members but a Dictionary's.
			next = node.get_indexed(NodePath(walked + ":" + name))
			found = next != null or (typeof(value) == TYPE_DICTIONARY and (value as Dictionary).has(name))
		if not found and to_set and i == names.get_subname_count() - 1:
			found = typeof(value) == TYPE_DICTIONARY or (typeof(value) == TYPE_OBJECT and name.begins_with("metadata/"))
		if not found:
			return "%s has no property %s%s" % [path, prop, "" if walked == "" else " (%s is %s)" % [walked, value]]
		value = next
		walked = name if walked == "" else walked + ":" + name
	return ""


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
	var node: Node = null
	if path == "" or path == ".":
		node = _scene
	elif path.begins_with("/"):
		node = root.get_node_or_null(path)
	else:
		node = _scene.get_node_or_null(path)
	if node != null:
		_found[path] = true
	return node


# Condition: { node, [prop], equals | not_equals | gt | ge | lt | le | contains | exists }
func _check(cond: Variant) -> String:
	if typeof(cond) != TYPE_DICTIONARY:
		return "condition must be an object"
	var node := _node(str(cond.get("node", ".")))
	if cond.has("exists"):
		var found := node != null
		var parent := str(cond.get("node", ".")).get_base_dir()
		if not found and not bool(cond["exists"]) and not _found.has(str(cond.get("node", "."))) and _node(parent) == null:
			return "node %s is missing, and so is its parent %s: is the path right? (a node an earlier step found may go with its parent)" % [
				cond.get("node", "."), parent]
		return "" if found == bool(cond["exists"]) else "node %s %s" % [cond.get("node", "."), "is missing" if not found else "exists"]
	if node == null:
		return "no node %s" % cond.get("node", ".")
	var prop := str(cond.get("prop", ""))
	if prop == "":
		return "condition needs a prop"
	var unknown := _missing_property(node, prop, str(cond.get("node", ".")))
	if unknown != "":
		return unknown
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


# JSON numbers arrive as floats, so compare numbers by value.
func _same(a: Variant, b: Variant) -> bool:
	if (typeof(a) == TYPE_INT or typeof(a) == TYPE_FLOAT) and (typeof(b) == TYPE_INT or typeof(b) == TYPE_FLOAT):
		return is_equal_approx(float(a), float(b))
	return str(a) == str(b)
