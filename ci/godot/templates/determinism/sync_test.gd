# GGPO's SyncTest for a simulation in GDScript: every tick, step, then go back `depth` ticks, step those again and compare.
# A difference is state save() misses, a random draw from outside it, or a step that depends on more than its input;
# rollback, replays and rewind repeat ticks exactly like this. The answer names the first field that differs. Copy this
# file into the game's test folder:
#
#   assert_eq(SyncTest.run(BallSim.new(), inputs), "")     # inputs: one per tick, from a recorded game or a seeded script
#
# The simulation is any object with
#   save() -> Variant            a dictionary (or array) of values with everything step() reads or writes
#   load_state(state) -> void    puts it back ("load" is taken: GDScript has a global function of that name)
#   step(input) -> void          one tick
# depth is the rollback window. Depth 1 misses state that goes stale over several ticks (a value refreshed every few ticks
# that save() leaves out); 7 finds it. C#: DeterminismCheck.SyncTest in the kit's C# example.
class_name SyncTest
extends RefCounted

const OBJECT := "save() holds an object at %s: save its values, a copy would share it"


## "" when every tick repeats, else "tick 12: .balls[1].v: -1.02, then -0.97": the first run's value, then the second's.
static func run(sim: Object, inputs: Array, depth := 7) -> String:
	assert(depth >= 1, "depth must be 1 or more")
	var states := [_copy(sim.save())]     # states[i]: the first run's state after tick `first` + i
	var first := 0
	var object := _find_object(states[0], "")
	if object != "":
		return OBJECT % object
	for t in inputs.size():
		sim.step(inputs[t])
		states.append(_copy(sim.save()))
		object = _find_object(states[-1], "")
		if object != "":
			return OBJECT % object
		if states.size() > depth + 1:
			states.pop_front()
			first += 1
		sim.load_state(_copy(states[0]))
		for k in range(first, t + 1):
			sim.step(inputs[k])
			var difference := first_difference(states[k - first + 1], sim.save())
			if difference != "":
				return "tick %d: %s" % [k + 1, difference]
	return ""


## The path and both values of the first place two saved states differ, bit for bit, or "".
static func first_difference(a: Variant, b: Variant, path := "") -> String:
	if var_to_bytes(a) == var_to_bytes(b):
		return ""
	if a is Dictionary and b is Dictionary:
		for key: Variant in a:
			if not b.has(key):
				return "%s.%s: %s, then missing" % [path, key, _text(a[key])]
			var inner := first_difference(a[key], b[key], "%s.%s" % [path, key])
			if inner != "":
				return inner
		for key: Variant in b:
			if not a.has(key):
				return "%s.%s: missing, then %s" % [path, key, _text(b[key])]
		return "%s: the same entries in another order, which a loop over them sees" % (path if path != "" else "the state")
	if _is_list(a) and typeof(a) == typeof(b):
		for i in mini(a.size(), b.size()):
			var inner := first_difference(a[i], b[i], "%s[%d]" % [path, i])
			if inner != "":
				return inner
		return "%s: %d items, then %d" % [path, a.size(), b.size()]
	var kinds := ["", ""] if typeof(a) == typeof(b) else [" (%s)" % type_string(typeof(a)), " (%s)" % type_string(typeof(b))]
	return "%s: %s%s, then %s%s" % [path if path != "" else "the state", _text(a), kinds[0], _text(b), kinds[1]]


static func _is_list(value: Variant) -> bool:
	return value is Array or typeof(value) >= TYPE_PACKED_BYTE_ARRAY


# All the digits of a float: 0.1 and the float one bit above it must not read the same.
static func _text(value: Variant) -> String:
	return String.num_scientific(value) if value is float else var_to_str(value)


static func _copy(state: Variant) -> Variant:
	if state is Dictionary or state is Array:
		return state.duplicate(true)
	return state.duplicate() if _is_list(state) else state     # a packed array's duplicate() takes no argument


static func _find_object(value: Variant, path: String) -> String:
	# By type: `is` raises an error on a freed object. A Callable or a Signal refers to its object, unless
	# it is empty.
	if typeof(value) == TYPE_OBJECT or (typeof(value) in [TYPE_CALLABLE, TYPE_SIGNAL] and not value.is_null()):
		return path if path != "" else "the top"
	if value is Dictionary:
		for key: Variant in value:
			if _find_object(key, "key") != "":
				return "%s (one of its keys)" % (path if path != "" else "the top")
			var found := _find_object(value[key], "%s.%s" % [path, key])
			if found != "":
				return found
	elif value is Array:
		for i: int in value.size():
			var found := _find_object(value[i], "%s[%d]" % [path, i])
			if found != "":
				return found
	return ""
