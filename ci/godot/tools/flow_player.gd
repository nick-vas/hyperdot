# Plays one *.flow.json against the real scene tree, for flows.gd (headless, every flow) and shot.gd (shot -Flow: with a display, a
# picture at each "shot" step). A flow is a scene plus steps (press, action, hold, resize, wait, assert, shot...); the format is in
# .agents/skills/ui-flows/SKILL.md. begin() once, then play() and clean_up() per flow, then end().
extends RefCounted

const FRAME_LIMIT := 3600
# Godot's largest texture side; a window bigger than this cannot be drawn anyway.
const MAX_SIZE := 16384
# What an autoload names its reset method: GDScript style, and C# style.
const RESET_METHODS := ["hyperdot_reset_flow_state", "HyperdotResetFlowState"]
# Each step and the other keys it reads. A step may hold several, which run in the order they are written, but a "shot" step stands alone.
# "hold" is a step of its own and, beside "action", its number of frames.
const STEPS := {
	"wait": [], "press": ["force"], "action": ["hold", "strength"], "hold": ["strength"], "release": [], "resize": [],
	"set": ["prop", "value"], "call": ["method", "args"], "assert": [], "wait_until": ["timeout"], "wait_signal": ["timeout"], "shot": [],
}
const OPERATORS := ["equals", "not_equals", "gt", "ge", "lt", "le", "contains"]
# In front of a node's path: the control that shows this text instead. No node name can hold a ":", so it is never a path.
const BY_TEXT := "text:"
const FLOW_KEYS := ["scene", "seed", "steps"]
# JSON has no comments: these keys, and any that starts with "_", "/" or "$", are the author's own notes, in a flow, a step or a condition.
const WHOLE_TYPES := [TYPE_VECTOR2I, TYPE_VECTOR3I, TYPE_VECTOR4I, TYPE_RECT2I]
const NOTE_KEYS := ["name", "note", "comment", "description"]
const SIZE_HINT := "resize needs [width, height] in pixels, whole numbers from 1 to %d" % MAX_SIZE

var tree: SceneTree
var root: Window
# Why the last flow failed, "" when it passed.
var failure := ""
# The window size every flow starts at: the size the game opens at unless set before begin().
var size := Vector2i.ZERO
# Takes the picture of a "shot" step: called with its name, returns "" or why there is none. Not set, the step only leaves a note.
var shoot := Callable()

var _scene: Node
# Whether this flow's scene was loaded, also once the game freed it (a freed node equals null).
var _loaded := false
# How many "shot" steps this flow has reached.
var pictures := 0
# The "shot" steps of this flow that took no picture.
var _not_taken: Array[String] = []
# Whether a press moved the mouse during this flow.
var _mouse_moved := false
# The node paths this flow has found so far: "exists": false on one of them is no typo, even when its parent went too.
var _found := {}
# The signal this step waits for: whether it came, since the step began. null without one.
var _heard: Variant = null
# Why the last "text:" lookup found no single control ("" when it did), and how many it found.
var _no_text := ""
var _shown := 0
# Actions pressed by a hold step and not yet released, in the order they were held.
var _held: Array[String] = []
# The children of the root window when the first flow starts (the autoloads): whatever a flow adds there later is its own.
var _baseline: Array[Node] = []
# Engine.max_physics_steps_per_frame before the run, put back at the end.
var _physics_steps := 8


# Call once, after the engine's first frame. The first flow starts from the state the game starts in, not from what its autoloads were
# left with by their own _ready.
func begin(scene_tree: SceneTree) -> void:
	tree = scene_tree
	root = tree.root
	if size == Vector2i.ZERO:
		size = _project_size()
	_baseline = root.get_children()
	_physics_steps = Engine.max_physics_steps_per_frame
	var notes := _reset_autoload_state()
	if not notes.is_empty():
		print("@@flow note (before the first flow) %s" % "; ".join(notes))


# Call once, after the last flow.
func end() -> void:
	Engine.max_physics_steps_per_frame = _physics_steps


# The scene the flow is in: its own, or the one the game changed to since (a level launched from a gym), null between two.
func scene() -> Node:
	if is_instance_valid(_scene) and not _scene.is_queued_for_deletion():
		return _scene
	if is_instance_valid(tree.current_scene):
		return tree.current_scene
	# A game that swaps its scenes by hand (add_child on the root) sets no current_scene: the last one it added.
	var children := root.get_children()
	children.reverse()
	for child in children:
		if not child in _baseline and not child.is_queued_for_deletion():
			return child
	return null


# Loads the flow's scene and plays its steps; failure is "" when every one passed. clean_up() follows, always.
func play(path: String) -> void:
	failure = ""
	_not_taken.clear()
	pictures = 0
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		failure = "not a JSON object"
		return
	var flow: Dictionary = parsed
	failure = _repeated_key(FileAccess.get_file_as_string(path))
	if failure == "":
		failure = _flow_key_problem(flow)
	if failure != "":
		return
	var scene_path: String = str(flow.get("scene", ""))
	if scene_path == "":
		failure = "missing \"scene\""
		return
	if typeof(flow.get("steps", [])) != TYPE_ARRAY:
		failure = "\"steps\" is not a list"
		return
	if flow.has("seed") and (not _is_number(flow["seed"]) or _number(flow["seed"]) != floorf(_number(flow["seed"]))):
		failure = "\"seed\" is a whole number, not %s" % JSON.stringify(flow["seed"])
		return
	var steps: Array = flow.get("steps", [])
	var packed := load(scene_path) as PackedScene
	if packed == null:
		failure = "cannot load %s" % scene_path
		return
	# A fixed seed makes randomness repeatable, so a flow is a test and not a gamble.
	var chosen: Variant = flow.get("seed", 0)
	# Text is read as an int where it is one: a float would round a seed past 2^53.
	seed((chosen as String).to_int() if typeof(chosen) == TYPE_STRING and (chosen as String).is_valid_int() else int(_number(chosen)))
	# Headless Godot opens a 64x64 window; start each flow at the size the game opens at, and undo the last flow's resize.
	if root.size != size:
		root.size = size
	_held.clear()
	_found.clear()
	_scene = packed.instantiate()
	root.add_child(_scene)
	tree.current_scene = _scene
	_loaded = true
	await tree.process_frame
	# Input sent by a step is handled once per drawn frame, before that frame's physics ticks. A machine that falls behind
	# runs several physics ticks in one drawn frame, so "wait 4" could end inside the frame the input was sent in and the
	# next assert read the game from before it. One physics tick per drawn frame makes every awaited physics frame also
	# let a drawn frame pass. Set after the scene's _ready, so a game that sets its own value is overridden for the run.
	Engine.max_physics_steps_per_frame = 1

	if not steps.any(func(step: Variant) -> bool: return typeof(step) == TYPE_DICTIONARY and (step.has("assert") or step.has("wait_until") or step.has("wait_signal"))):
		print("@@flow unchecked %s" % path)
	for i in steps.size():
		var step: Variant = steps[i]
		if typeof(step) != TYPE_DICTIONARY:
			failure = "step %d is not an object" % (i + 1)
			break
		var problem: String = await _step(step)
		if problem != "":
			# On one line, as the kit reads it.
			failure = ("step %d (%s): %s" % [i + 1, JSON.stringify(step, "", false), problem]).replace("\n", "\\n")
			break
	if not _not_taken.is_empty():
		print("@@flow note %s took no picture for its shot step%s (%s): shot -Flow does" % [path, "" if _not_taken.size() == 1 else "s", ", ".join(_not_taken)])

	# An action left held would leak into what the flow asserted (and, unreleased, hide a missing release in the game).
	if failure == "" and not _held.is_empty():
		failure = "the flow ended with %s still held (add { \"release\": \"%s\" })" % [", ".join(_held), _held[0]]
	_held.clear()


# Frees the flow's scene and puts back what the flow left behind.
func clean_up(path: String) -> void:
	if not _loaded:
		return
	_loaded = false
	for action in InputMap.get_actions():
		Input.action_release(action)
	if is_instance_valid(_scene):
		_scene.queue_free()
	await tree.process_frame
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
	if tree.paused:
		found.append("left the tree paused (unpaused)")
		tree.paused = false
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
		await tree.process_frame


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


# Returns "" when the step passed, else the reason it failed. Whatever the step says is done or checked, or the step fails.
func _step(step: Dictionary) -> String:
	var verbs := _verbs(step)
	var problem := _step_key_problem(step, verbs)
	if problem != "":
		return problem
	# The signal is listened for before the rest of the step runs: a press may emit it at once.
	var stop := Callable()
	if step.has("wait_signal"):
		var listening: Variant = _listen(step["wait_signal"])
		if listening is String:
			return listening
		stop = listening
	for verb in verbs:
		problem = await _do(verb, step)
		if problem != "":
			break
	if stop.is_valid():
		stop.call()
	return problem


# Connects to the signal of a wait_signal step: what disconnects it again, or why it cannot.
func _listen(cond: Dictionary) -> Variant:
	var path := str(cond.get("node", "."))
	var name := str(cond.get("signal", ""))
	var node := _node(path)
	if node == null:
		return _none(path)
	if not node.has_signal(name):
		var names: Array = node.get_signal_list().map(func(s: Dictionary) -> String: return s["name"])
		var near := _closest(name, names)
		return "%s has no signal \"%s\"%s" % [path, name, "; did you mean \"%s\"?" % near if near != "" else ""]
	var heard := [false]
	_heard = heard
	# Up to ten arguments, of any type: a game may emit more than the signal declares.
	var hear := func(_a: Variant = null, _b: Variant = null, _c: Variant = null, _d: Variant = null, _e: Variant = null, _f: Variant = null,
			_g: Variant = null, _h: Variant = null, _i: Variant = null, _j: Variant = null) -> void: heard[0] = true
	node.connect(name, hear)
	# By reference: calling a lambda that holds a freed node is an engine error, and that would fail the flow.
	var emitter: WeakRef = weakref(node)
	return func() -> void:
		var alive := emitter.get_ref() as Node
		if alive != null and alive.is_connected(name, hear):
			alive.disconnect(name, hear)


# What the step does, in the order it is written (a parsed JSON object keeps it).
func _verbs(step: Dictionary) -> Array[String]:
	var verbs: Array[String] = []
	for key: String in step:
		if STEPS.has(key) and not (key == "hold" and step.has("action")):
			verbs.append(key)
	return verbs


func _do(verb: String, step: Dictionary) -> String:
	if verb == "wait":
		for _n in _frames(step["wait"]):
			await tree.physics_frame
		return ""
	if verb == "press":
		var button := _node(str(step["press"]), true)
		if button == null:
			return _none(str(step["press"]))
		if not button is BaseButton:
			return "%s is not a button" % step["press"]
		var force: Variant = step.get("force", false)
		if typeof(force) != TYPE_BOOL:
			return "force is true or false, not %s" % JSON.stringify(force)
		if force:
			(button as BaseButton).pressed.emit()
			await tree.process_frame
			return ""
		return await _click(button as BaseButton, str(step["press"]))
	if verb == "action":
		var action := str(step["action"])
		if not InputMap.has_action(action):
			return "no input action %s (see Project Settings > Input Map)" % action
		if action in _held:
			return "%s is held by a hold step; release it first" % action
		_send_action(action, true, float(step.get("strength", 1.0)))
		for _n in maxi(_frames(step.get("hold", 1)), 1):
			await tree.physics_frame
		_send_action(action, false)
		await tree.physics_frame
		return ""
	if verb == "hold":
		if typeof(step["hold"]) != TYPE_STRING:
			return "hold needs an input action name (to hold for N frames, use { \"action\": \"name\", \"hold\": N })"
		var action := str(step["hold"])
		if not InputMap.has_action(action):
			return "no input action %s (see Project Settings > Input Map)" % action
		if action in _held:
			return "%s is already held" % action
		_send_action(action, true, float(step.get("strength", 1.0)))
		_held.append(action)
		await tree.physics_frame
		return ""
	if verb == "release":
		var action := str(step["release"])
		if not InputMap.has_action(action):
			return "no input action %s (see Project Settings > Input Map)" % action
		if not action in _held:
			return "%s is not held (hold it first with { \"hold\": \"%s\" })" % [action, action]
		_send_action(action, false)
		_held.erase(action)
		await tree.physics_frame
		return ""
	if verb == "resize":
		var wanted := _size(step["resize"])
		if wanted == Vector2i.ZERO:
			return "%s, got %s" % [SIZE_HINT, JSON.stringify(step["resize"])]
		# Setting the root Window's size takes the path an OS resize takes (stretch, size_changed, Controls' resized).
		# DisplayServer.window_set_size does nothing headless, and under X11 the root did not hear of it either.
		root.size = wanted
		await tree.process_frame
		return ""
	if verb == "set":
		var target := _node(str(step["set"]))
		if target == null:
			return _none(str(step["set"]))
		if str(step.get("prop", "")) == "":
			return "set needs a prop"
		if not step.has("value"):
			return "set needs a value"
		var unknown := _missing_property(target, str(step["prop"]), str(step["set"]), true)
		if unknown != "":
			return unknown
		var current: Variant = target.get_indexed(NodePath(str(step["prop"])))
		var numbers := _member_count(current)
		var value: Variant = step["value"]
		if typeof(value) == TYPE_ARRAY and numbers > 0:
			# Godot leaves a vector as it is when given a list, without an error.
			value = _from_numbers(current, value)
			if value == null:
				return "%s.%s is the %s %s: set it to %d %snumbers, not %s" % [step["set"], step["prop"], type_string(typeof(current)),
					str(current), numbers, "whole " if typeof(current) in WHOLE_TYPES else "", JSON.stringify(step["value"])]
		elif typeof(value) == TYPE_ARRAY and _is_list(current):
			value = _as_list(current, value)
		target.set_indexed(NodePath(str(step["prop"])), value)
		return _not_taken_by(target, step, current)
	if verb == "call":
		var callee := _node(str(step["call"]))
		if callee == null:
			return _none(str(step["call"]))
		var method := str(step.get("method", ""))
		if not callee.has_method(method):
			return "%s has no method %s" % [step["call"], method]
		callee.callv(method, step.get("args", []))
		await tree.process_frame
		return ""
	if verb == "assert":
		return _check(step["assert"])
	if verb == "wait_until":
		var limit := mini(_frames(step.get("timeout", 300)), FRAME_LIMIT)
		for _n in limit:
			if _check(step["wait_until"]) == "":
				return ""
			await tree.physics_frame
		return "condition not met after %d frames: %s" % [limit, _check(step["wait_until"])]
	if verb == "wait_signal":
		var limit := mini(_frames(step.get("timeout", 300)), FRAME_LIMIT)
		var cond: Dictionary = step["wait_signal"]
		for _n in limit:
			if _heard[0]:
				return ""
			await tree.physics_frame
		return "" if _heard[0] else "%s did not emit %s within %d frames" % [cond.get("node", "."), cond["signal"], limit]
	if verb == "shot":
		var picture: Variant = step["shot"]
		if typeof(picture) != TYPE_STRING or RegEx.create_from_string("^[A-Za-z0-9_-]+$").search(picture) == null:
			return "shot needs a name for the picture: letters, digits, _ and -"
		pictures += 1
		if not shoot.is_valid():
			_not_taken.append(picture)
			return ""
		return await shoot.call(picture)
	return "unknown step %s" % verb


# Why a key of the flow itself would be ignored, or "". A key that is close to one the flow or a step takes is a slip ("step"); any other
# is left to its author.
func _flow_key_problem(flow: Dictionary) -> String:
	for key: String in flow:
		if key in FLOW_KEYS or _is_note(key):
			continue
		if STEPS.has(key):
			return "\"%s\" is a step: put it in \"steps\"" % key
		var near := _closest(key, FLOW_KEYS + STEPS.keys())
		if near != "":
			return "unknown key \"%s\"; did you mean \"%s\"? (a note of your own starts with \"_\")" % [key, near]
		for verb: String in STEPS:
			if key in STEPS[verb]:
				return "\"%s\" goes with a %s step: put it there" % [key, verb]
	return ""


# Why something the step says would be ignored or cannot be used, or "".
func _step_key_problem(step: Dictionary, verbs: Array[String]) -> String:
	var notes := step.keys().filter(_is_note).size()
	if verbs.is_empty():
		if notes > 0 and notes == step.size():
			return ""
		for key: String in step:
			var near := "" if _is_note(key) else _closest(key, STEPS.keys())
			if near != "":
				return "unknown step \"%s\"; did you mean \"%s\"?" % [key, near]
		return "unknown step (use %s)" % ", ".join(STEPS.keys())
	if step.has("shot") and step.size() - notes > 1:
		return "a shot step holds only its name; give the rest a step of its own"
	var options: Array = []
	for verb in verbs:
		options.append_array(STEPS[verb])
	for key: String in step:
		if key in verbs or key in options or _is_note(key):
			continue
		for verb: String in STEPS:
			if key in STEPS[verb]:
				return "\"%s\" goes with %s, which this step does not have" % [key, verb]
		return "%s takes no \"%s\"%s" % [" and ".join(verbs), key, _hint(key, options + STEPS.keys())]
	for key: String in ["wait", "timeout"]:
		if step.has(key) and _frames(step[key]) < 0:
			return "%s is a whole number of frames, not %s" % [key, JSON.stringify(step[key])]
	if step.has("action") and step.has("hold") and _frames(step["hold"]) < 0:
		return "hold beside action is a whole number of frames, not %s (to keep an action held, give it a hold step of its own)" % JSON.stringify(step["hold"])
	if step.has("strength") and not _is_number(step["strength"]):
		return "strength is a number, not %s" % JSON.stringify(step["strength"])
	if step.has("args") and typeof(step["args"]) != TYPE_ARRAY:
		return "args is a list, not %s" % JSON.stringify(step["args"])
	if step.has("wait_signal"):
		var cond: Variant = step["wait_signal"]
		if typeof(cond) != TYPE_DICTIONARY or typeof((cond as Dictionary).get("signal")) != TYPE_STRING:
			return "wait_signal needs { \"node\": \"<path>\", \"signal\": \"<name>\" }"
		for key: String in cond:
			if not key in ["node", "signal"] and not _is_note(key):
				return "wait_signal has no \"%s\"%s" % [key, _hint(key, ["node", "signal"])]
		# Keys run in the order they are written, so this would wait for what the press has not done yet.
		for verb in verbs.slice(verbs.find("wait_signal") + 1):
			if not verb in ["wait", "assert", "wait_until"]:
				return "\"%s\" comes after wait_signal, so it would run only once the signal had come: write it before wait_signal, or in a step of its own" % verb
	for key: String in ["assert", "wait_until"]:
		var problem := _condition_key_problem(step[key]) if step.has(key) else ""
		if problem != "":
			return problem
	return ""


func _condition_key_problem(cond: Variant) -> String:
	if typeof(cond) != TYPE_DICTIONARY:
		return "condition must be an object"
	var known: Array = ["node", "prop", "exists"] + OPERATORS
	for key: String in cond:
		if not key in known and not _is_note(key):
			return "a condition has no \"%s\"%s" % [key, _hint(key, known)]
	if cond.has("exists"):
		if typeof(cond["exists"]) != TYPE_BOOL and not _is_number(cond["exists"]):
			return "exists is true or false, not %s" % JSON.stringify(cond["exists"])
		if not bool(_number(cond["exists"])) and (cond.has("prop") or OPERATORS.any(func(op: String) -> bool: return cond.has(op))):
			return "with \"exists\": false there is no node whose prop could be checked; check the prop in a step of its own"
	return ""


func _is_note(key: String) -> bool:
	return key in NOTE_KEYS or key.begins_with("_") or key.begins_with("/") or key.begins_with("$")


func _is_number(value: Variant) -> bool:
	return typeof(value) in [TYPE_INT, TYPE_FLOAT] or (typeof(value) == TYPE_STRING and (value as String).is_valid_float())


func _number(value: Variant) -> float:
	return (value as String).to_float() if typeof(value) == TYPE_STRING else float(value)


# A whole number of frames, also written as text ("60"), else -1.
func _frames(value: Variant) -> int:
	if not _is_number(value) or _number(value) < 0 or _number(value) != floorf(_number(value)):
		return -1
	return int(_number(value))


# "; did you mean "x"?", or the keys there are when none is close.
func _hint(key: String, names: Array) -> String:
	var near := _closest(key, names)
	return "; did you mean \"%s\"?" % near if near != "" else " (it takes %s)" % ", ".join(names)


# The name a slip or two away from the key (one for a short name), or "".
func _closest(key: String, names: Array) -> String:
	var best := ""
	var least := 3
	for name: String in names:
		var slips := _slips(key.to_lower(), name)
		if slips < least and slips <= maxi(1, floori(name.length() / 3.0)):
			best = name
			least = slips
	return best


# How many letters to add, drop, change or swap with the next one to make a into b.
func _slips(a: String, b: String) -> int:
	var rows: Array[PackedInt32Array] = []
	for i in a.length() + 1:
		var row := PackedInt32Array()
		row.resize(b.length() + 1)
		for j in b.length() + 1:
			if i == 0 or j == 0:
				row[j] = i + j
				continue
			var change := 0 if a[i - 1] == b[j - 1] else 1
			row[j] = mini(mini(rows[i - 1][j] + 1, row[j - 1] + 1), rows[i - 1][j - 1] + change)
			if i > 1 and j > 1 and a[i - 1] == b[j - 2] and a[i - 2] == b[j - 1]:
				row[j] = mini(row[j], rows[i - 2][j - 2] + 1)
		rows.append(row)
	return rows[a.length()][b.length()]


# Clicks the button as a player would, at its centre with the mouse button it takes, so a hidden, disabled, covered or
# scrolled-away button is not pressed, and one that is runs button_down, button_up, its toggle and pressed. Passes only when the
# button emitted pressed; else says why the click did not press it.
func _click(button: BaseButton, path: String) -> String:
	const FORCE := "(\"force\": true emits pressed anyway)"
	# A step before this one may have shown a menu or scrolled a list: containers place their children at the end of the frame.
	await tree.process_frame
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
		return "%s does not process%s, so a player cannot press it %s" % [path, " while the tree is paused" if tree.paused else "", FORCE]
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
	await tree.process_frame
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
	# Between two scenes there is none.
	var stage := scene()
	if stage == null:
		return str(node.get_path())
	if node == stage:
		return "the scene's root %s" % node.name
	return str(stage.get_path_to(node)) if stage.is_ancestor_of(node) else str(node.get_path())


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


func _node(path: String, button := false) -> Node:
	var node: Node = null
	var stage := scene()
	_no_text = ""
	_shown = 0
	if path.begins_with(BY_TEXT):
		node = _with_text(path.trim_prefix(BY_TEXT), button)
	elif path.begins_with("/"):
		node = root.get_node_or_null(path)
	elif path == "" or path == ".":
		node = stage
	elif stage != null:
		node = stage.get_node_or_null(path)
	if node != null:
		_found[path] = true
	return node


# Why there is no such node, for a path or a "text:".
func _none(path: String) -> String:
	if _no_text == "":
		return "no node %s" % path
	return _no_text + ("; give the path of the one you mean" if _shown > 1 else "")


# The one control on screen that shows this text (as the player reads it, translated), or null with _no_text saying why.
func _with_text(text: String, button: bool) -> Node:
	var kind := "button" if button else "control"
	var found: Array[Control] = []
	var seen: Array[String] = []
	for control: Control in root.find_children("*", "BaseButton" if button else "Control", true, false):
		var shown := _shown_text(control)
		if shown == "" or not control.is_visible_in_tree() or _transparent(control):
			continue
		if shown == text:
			found.append(control)
		elif seen.size() < 12 and not JSON.stringify(shown.left(40)) in seen:
			seen.append(JSON.stringify(shown.left(40)))
	_shown = found.size()
	if _shown == 1:
		return found[0]
	if _shown == 0:
		_no_text = "no %s on screen shows \"%s\" (%s)" % [kind, text, "there: %s" % ", ".join(seen) if not seen.is_empty() else "none there has text"]
	else:
		_no_text = "%d %ss on screen show \"%s\": %s" % [_shown, kind, text, ", ".join(found.map(_name_of))]
	return null


func _shown_text(control: Control) -> String:
	# A label that types its text out and has not begun shows nothing.
	if (control is Label or control is RichTextLabel) and control.get("visible_characters") == 0:
		return ""
	if control is RichTextLabel:
		return (control as RichTextLabel).get_parsed_text().strip_edges()
	if not "text" in control:
		return ""
	var text := str(control.get("text"))
	# What a player typed is not translated; the hint in an empty field is.
	if control is LineEdit or control is TextEdit:
		return (text if text != "" else control.atr(str(control.get("placeholder_text")))).strip_edges()
	text = control.atr(text).strip_edges()
	return text.to_upper() if control is Label and (control as Label).uppercase else text


# Faded out entirely, itself or through what it is in.
func _transparent(control: Control) -> bool:
	if is_zero_approx(control.self_modulate.a):
		return true
	var item: Node = control
	while item is CanvasItem:
		if is_zero_approx((item as CanvasItem).modulate.a):
			return true
		# A top-level item does not take the colour of what it is in.
		if (item as CanvasItem).top_level:
			return false
		item = item.get_parent()
	return false


# Condition: { node, [exists], [prop with one or more of OPERATORS] }; every part of it must hold.
func _check(cond: Dictionary) -> String:
	var path := str(cond.get("node", "."))
	var node := _node(path)
	var asked := OPERATORS.filter(func(op: String) -> bool: return cond.has(op))
	if cond.has("exists"):
		var wanted := bool(_number(cond["exists"]))
		# A text can be on screen more than once: then it exists, though no step can tell which one is meant.
		var found := node != null or _shown > 1
		var parent := path.get_base_dir()
		if not found and not wanted and not path.begins_with(BY_TEXT) and not _found.has(path) and _node(parent) == null:
			return "node %s is missing, and so is its parent %s: is the path right? (a node an earlier step found may go with its parent)" % [path, parent]
		if found != wanted:
			return _no_text if _no_text != "" else "node %s %s" % [path, "exists" if found else "is missing"]
		if not cond.has("prop") and asked.is_empty():
			return ""
	if node == null:
		return _none(path)
	var prop := str(cond.get("prop", ""))
	if prop == "":
		return "condition needs a prop"
	var unknown := _missing_property(node, prop, path)
	if unknown != "":
		return unknown
	if asked.is_empty() and not cond.has("exists"):
		return "condition has no operator (%s, exists)" % ", ".join(OPERATORS)
	var actual: Variant = node.get_indexed(NodePath(prop))
	for op: String in asked:
		var expected: Variant = cond[op]
		var ok := false
		match op:
			"equals", "not_equals":
				var numbers := _member_count(actual)
				if typeof(expected) == TYPE_ARRAY and numbers > 0 and (expected as Array).size() != numbers and not (actual is Color and (expected as Array).size() == 3):
					return "%s.%s is the %s %s: compare it with %d numbers, not %s" % [path, prop, type_string(typeof(actual)), str(actual), numbers, JSON.stringify(expected)]
				if (typeof(expected) == TYPE_DICTIONARY and numbers > 0) or (typeof(expected) == TYPE_ARRAY and numbers == 0 and actual != null and not _is_list(actual)):
					return "%s.%s is the %s %s, which %s cannot equal" % [path, prop, type_string(typeof(actual)), str(actual), JSON.stringify(expected)]
				ok = _same(actual, expected) == (op == "equals")
			"gt": ok = actual > expected
			"ge": ok = actual >= expected
			"lt": ok = actual < expected
			"le": ok = actual <= expected
			"contains": ok = _contains(actual, expected)
		if not ok:
			if op == "contains" and (_is_list(actual) or typeof(actual) == TYPE_DICTIONARY):
				return "%s.%s is %s, which has no %s equal to %s" % [path, prop, str(actual), "key" if typeof(actual) == TYPE_DICTIONARY else "member", JSON.stringify(expected)]
			return "%s.%s is %s, expected %s %s" % [path, prop, str(actual), op, _as_written(expected) if op == "contains" else str(expected)]
	return ""


# JSON numbers arrive as floats, so compare numbers by value; JSON has no vectors or colours, so compare those with a list member by member
# ([3, 4]; a Color also without its alpha), as well as lists and dictionaries.
func _same(a: Variant, b: Variant) -> bool:
	if typeof(a) == TYPE_INT and typeof(b) in [TYPE_INT, TYPE_FLOAT]:
		return float(a) == float(b)
	if typeof(a) == TYPE_FLOAT and typeof(b) in [TYPE_INT, TYPE_FLOAT]:
		return is_equal_approx(float(a), float(b))
	# "(3, 4)", as Godot prints a vector.
	if typeof(b) == TYPE_STRING and _member_count(a) > 0 and (b as String).begins_with("(") and (b as String).ends_with(")"):
		# (Not JSON.parse_string, which logs an error for the "inf" of Vector2.INF, and that fails the flow.)
		var json := JSON.new()
		if json.parse("[%s]" % (b as String).substr(1, (b as String).length() - 2)) == OK:
			return _same(a, json.data)
	if typeof(b) == TYPE_ARRAY:
		var members := _members(a)
		if a is Color and (b as Array).size() == 3:
			members.resize(3)
		if members.size() != (b as Array).size() or (members.is_empty() and not _is_list(a)):
			return false
		for i in members.size():
			if not _same(members[i], b[i]):
				return false
		return true
	if typeof(a) == TYPE_DICTIONARY and typeof(b) == TYPE_DICTIONARY:
		if a.size() != b.size():
			return false
		for key: Variant in b:
			if not a.has(key) or not _same(a[key], b[key]):
				return str(a) == str(b)
		return true
	return str(a) == str(b)


# A list contains a member and a dictionary a key, each equal as `equals` compares; anything else is compared as text.
func _contains(actual: Variant, expected: Variant) -> bool:
	if _is_list(actual) or typeof(actual) == TYPE_DICTIONARY:
		var members: Array = _members(actual) if _is_list(actual) else (actual as Dictionary).keys()
		return members.any(func(member: Variant) -> bool: return _same(member, expected))
	return _as_written(expected) in str(actual)


# A value to look for in a text: JSON.parse reads 12 as 12.0, which "12 coins" does not contain (#600). 1.0 is then 1 too.
func _as_written(value: Variant) -> String:
	if typeof(value) == TYPE_FLOAT and value == floorf(value) and absf(value) < 1e15:
		return str(int(value))
	return str(value)


# How many numbers a vector, a colour or a rectangle is made of, 0 for anything else.
func _member_count(value: Variant) -> int:
	return 0 if _is_list(value) else _members(value).size()


func _is_list(value: Variant) -> bool:
	return typeof(value) == TYPE_ARRAY or typeof(value) >= TYPE_PACKED_BYTE_ARRAY


func _members(value: Variant) -> Array:
	match typeof(value):
		TYPE_VECTOR2, TYPE_VECTOR2I:
			return [value.x, value.y]
		TYPE_VECTOR3, TYPE_VECTOR3I:
			return [value.x, value.y, value.z]
		TYPE_VECTOR4, TYPE_VECTOR4I, TYPE_QUATERNION:
			return [value.x, value.y, value.z, value.w]
		TYPE_COLOR:
			return [value.r, value.g, value.b, value.a]
		TYPE_RECT2, TYPE_RECT2I:
			return [value.position.x, value.position.y, value.size.x, value.size.y]
		TYPE_PLANE:
			return [value.x, value.y, value.z, value.d]
		TYPE_AABB:
			return [value.position.x, value.position.y, value.position.z, value.size.x, value.size.y, value.size.z]
	return Array(value) if _is_list(value) else []


# A list of numbers as the type of the value it replaces (a Color also without its alpha), or null when they do not fit it.
func _from_numbers(like: Variant, list: Array) -> Variant:
	if list.size() != _member_count(like) and not (like is Color and list.size() == 3):
		return null
	var n: Array[float] = []
	for item: Variant in list:
		if not _is_number(item):
			return null
		if typeof(like) in WHOLE_TYPES and _number(item) != floorf(_number(item)):
			return null
		n.append(_number(item))
	match typeof(like):
		TYPE_VECTOR2:
			return Vector2(n[0], n[1])
		TYPE_VECTOR2I:
			return Vector2i(int(n[0]), int(n[1]))
		TYPE_VECTOR3:
			return Vector3(n[0], n[1], n[2])
		TYPE_VECTOR3I:
			return Vector3i(int(n[0]), int(n[1]), int(n[2]))
		TYPE_VECTOR4:
			return Vector4(n[0], n[1], n[2], n[3])
		TYPE_VECTOR4I:
			return Vector4i(int(n[0]), int(n[1]), int(n[2]), int(n[3]))
		TYPE_QUATERNION:
			return Quaternion(n[0], n[1], n[2], n[3])
		TYPE_COLOR:
			return Color(n[0], n[1], n[2], n[3] if n.size() == 4 else (like as Color).a)
		TYPE_RECT2:
			return Rect2(n[0], n[1], n[2], n[3])
		TYPE_RECT2I:
			return Rect2i(int(n[0]), int(n[1]), int(n[2]), int(n[3]))
		TYPE_PLANE:
			return Plane(n[0], n[1], n[2], n[3])
		TYPE_AABB:
			return AABB(Vector3(n[0], n[1], n[2]), Vector3(n[3], n[4], n[5]))
	return null


# A JSON list for a property that holds a list: Godot leaves an Array[int] as it is when given an untyped one, and makes a [3, 4] in a
# PackedVector2Array (0, 0).
func _as_list(like: Variant, list: Array) -> Variant:
	var member: Variant = null
	match typeof(like):
		TYPE_PACKED_VECTOR2_ARRAY: member = Vector2.ZERO
		TYPE_PACKED_VECTOR3_ARRAY: member = Vector3.ZERO
		TYPE_PACKED_VECTOR4_ARRAY: member = Vector4.ZERO
		TYPE_PACKED_COLOR_ARRAY: member = Color.BLACK
		TYPE_ARRAY:
			if not (like as Array).is_typed():
				return list
			member = type_convert(null, (like as Array).get_typed_builtin())
	var items: Array = list.map(func(item: Variant) -> Variant:
		var made: Variant = _from_numbers(member, item) if typeof(item) == TYPE_ARRAY and _member_count(member) > 0 else null
		return item if made == null else made)
	if typeof(like) != TYPE_ARRAY:
		return items
	var typed: Array = (like as Array).duplicate()
	typed.assign(items)
	return typed


# Why a set step did nothing, or "": Godot drops a value of a type the property cannot hold, without an error. A setter may still change
# what it is given (clamp it, refuse it), so a value of the right type that did not stay is the game's own doing, and passes.
func _not_taken_by(target: Variant, step: Dictionary, was: Variant) -> String:
	if not is_instance_valid(target):
		return ""
	var value: Variant = step["value"]
	var now: Variant = (target as Node).get_indexed(NodePath(str(step["prop"])))
	if value == null or typeof(value) == typeof(now) or _same(now, value):
		return ""
	var dropped := false
	if typeof(now) in [TYPE_INT, TYPE_FLOAT]:
		dropped = typeof(value) == TYPE_STRING and not (value as String).is_valid_float()
	elif not (_is_number(value) and _member_count(now) == 0) and not (typeof(value) == TYPE_ARRAY and (_is_list(now) or _member_count(now) > 0)):
		dropped = typeof(now) == typeof(was) and _same(now, was)
	if not dropped:
		return ""
	var numbers := _member_count(now)
	return "%s.%s is the %s %s, which cannot be set to %s%s" % [step["set"], step["prop"], type_string(typeof(was)), str(was), JSON.stringify(value),
		" (give it a list of %d numbers)" % numbers if numbers > 0 else ""]


# Why an object of this (valid) JSON text that holds a key twice cannot be played, "" when none does: the parser keeps only the last, so what
# the first one says would be ignored. The author's notes may repeat.
func _repeated_key(text: String) -> String:
	var tokens := RegEx.create_from_string("\"(?:[^\"\\\\]|\\\\.)*\"(\\s*:)?|[{}]")
	var objects: Array[Dictionary] = []
	for token in tokens.search_all(text):
		var part := token.get_string()
		if part == "{":
			objects.append({})
		elif part == "}":
			objects.pop_back()
		elif token.get_string(1) != "" and not objects.is_empty():
			var key := str(JSON.parse_string(part.substr(0, part.rfind("\"") + 1)))
			if objects.back().has(key) and not _is_note(key):
				return "line %d has \"%s\" a second time in one object, where only the last counts: give each a step of its own" % [
					text.count("\n", 0, token.get_start()) + 1, key]
			objects.back()[key] = true
	return ""
