# sync_test.gd on a small simulation (balls in a box, pushed by the player), whole and with one planted bug each.
extends GutTest

const TICKS := 3600


class Balls extends RefCounted:
	var tick := 0
	var balls := [{"x": 0.0, "v": 1.0}, {"x": 5.0, "v": -1.0}]
	var rng := RandomNumberGenerator.new()

	func _init() -> void:
		rng.seed = 7

	func save() -> Variant:
		return {"tick": tick, "balls": balls, "rng": rng.state}

	func load_state(state: Variant) -> void:
		tick = state.tick
		balls = state.balls
		rng.state = state.rng

	func step(input: int) -> void:
		tick += 1
		for ball: Dictionary in balls:
			ball.v += input * 0.01 + (rng.randf() - 0.5) * 0.02
			ball.x += ball.v * 0.2
			if absf(ball.x) > 10.0:
				ball.x = clampf(ball.x, -10.0, 10.0)
				ball.v = -ball.v


## Bug: a draw from the global generator, which nothing saves.
class StrayDraw extends Balls:
	func step(input: int) -> void:
		super(input)
		balls[1].v += randf() * 0.05


## Bug: a value refreshed every 8 ticks that save() leaves out. Running one tick again reads the same stale value.
class StaleWind extends Balls:
	var wind := 0.0

	func step(input: int) -> void:
		super(input)
		if tick % 8 == 0:
			wind = balls[0].v * 0.01
		balls[0].x += wind


class LateDraw extends Balls:
	func step(input: int) -> void:
		super(input)
		if tick == 50:
			balls[1].v += randf() * 0.05


## Bug: load_state puts the balls back in another order.
class Reordered extends Balls:
	func load_state(state: Variant) -> void:
		super(state)
		balls = [{"v": balls[0].v, "x": balls[0].x}, balls[1]]


class HoldsObject extends Balls:
	func save() -> Variant:
		return {"tick": tick, "team": [{"generator": rng}]}


## An object that joins the state in the middle of the match.
class HoldsObjectLater extends Balls:
	var team := []

	func step(input: int) -> void:
		super(input)
		if tick == 20:
			team.append(RefCounted.new())      # a new one each time the tick runs

	func save() -> Variant:
		var state: Dictionary = super()
		state["team"] = team
		return state


## A state with one more value in it.
class Holds extends Balls:
	var held: Variant

	func _init(value: Variant) -> void:
		super()
		held = value

	func save() -> Variant:
		var state: Dictionary = super()
		state["held"] = held
		return state


## The whole state as bytes, as a rollback buffer often keeps it.
class Bytes extends Balls:
	func save() -> Variant:
		return var_to_bytes(super())

	func load_state(state: Variant) -> void:
		super(bytes_to_var(state))


class BytesStray extends Bytes:
	func step(input: int) -> void:
		super(input)
		balls[1].v += randf() * 0.05


func inputs(count := TICKS) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var out := []
	var held := 0
	for i in count:
		if rng.randi_range(0, 9) == 0:
			held = rng.randi_range(-1, 1)
		out.append(held)
	return out


func test_a_complete_simulation_repeats() -> void:
	for depth: int in [1, 7]:
		var started := Time.get_ticks_msec()
		assert_eq(SyncTest.run(Balls.new(), inputs(), depth), "")
		gut.p("sync_test: %d ticks at depth %d, %d ms" % [TICKS, depth, Time.get_ticks_msec() - started])


func test_a_stray_random_draw_is_named() -> void:
	for depth: int in [1, 7]:
		assert_string_starts_with(SyncTest.run(StrayDraw.new(), inputs(), depth), "tick 1: .balls[1].v: ")


func test_a_stale_value_needs_the_whole_window() -> void:
	assert_eq(SyncTest.run(StaleWind.new(), inputs(), 1), "", "depth 1 cannot see it")
	assert_string_starts_with(SyncTest.run(StaleWind.new(), inputs(), 7), "tick 2: .balls[0].x: ")


func test_order_and_objects_are_reported() -> void:
	assert_eq(SyncTest.run(Reordered.new(), inputs(10)), "tick 1: .balls[0]: the same entries in another order, which a loop over them sees")
	assert_eq(SyncTest.run(HoldsObject.new(), inputs(10)), "save() holds an object at .team[0].generator: save its values, a copy would share it")


func test_an_object_that_joins_later_is_reported() -> void:
	assert_eq(SyncTest.run(HoldsObjectLater.new(), inputs(30)), "save() holds an object at .team[0]: save its values, a copy would share it")


func test_what_refers_to_an_object_is_reported() -> void:
	var unit := RefCounted.new()
	var freed := Node.new()
	freed.free()
	for row: Array in [[{unit: "red"}, ".held (one of its keys)"], [{[unit]: 1}, ".held (one of its keys)"], [[unit.get_reference_count], ".held[0]"],
			[unit.script_changed, ".held"], [[freed], ".held[0]"]]:
		assert_eq(SyncTest.run(Holds.new(row[0]), inputs(3)), "save() holds an object at %s: save its values, a copy would share it" % row[1])
	var empty: Array[Node] = [null]
	for fine: Variant in [null, empty, Callable(), [Signal()], {1: null, "a": [&"b", ^"c", Vector2.ONE, PackedInt32Array([1])]}]:
		assert_eq(SyncTest.run(Holds.new(fine), inputs(3)), "", "no object in %s" % [fine])


func test_a_state_of_bytes_works() -> void:
	assert_eq(SyncTest.run(Bytes.new(), inputs(100), 7), "")
	assert_string_starts_with(SyncTest.run(BytesStray.new(), inputs(100), 7), "tick 1: [")


func test_first_difference() -> void:
	assert_eq(SyncTest.first_difference({"a": [1, NAN]}, {"a": [1, NAN]}), "", "NaN repeats")
	assert_eq(SyncTest.first_difference({"a": 1}, {"a": 1.0}), ".a: 1 (int), then 1 (float)", "another type")
	var zero := 0.0      # GDScript folds the constants [0.0] and [-0.0] into one
	assert_ne(SyncTest.first_difference([zero], [-zero]), "", "the sign of zero")
	assert_eq(SyncTest.first_difference({"a": 1, "b": 2}, {"a": 1}), ".b: 2, then missing")
	assert_eq(SyncTest.first_difference({"a": 1}, {"a": 1, "b": 2}), ".b: missing, then 2")
	assert_eq(SyncTest.first_difference({"a": [1, 2]}, {"a": [1]}), ".a: 2 items, then 1")
	assert_eq(SyncTest.first_difference(PackedInt32Array([1, 2]), PackedInt32Array([1, 3])), "[1]: 2, then 3")
	var line := SyncTest.first_difference([0.1], [0.1 + 1.4e-17])
	assert_ne(line.get_slice(", then ", 0).trim_prefix("[0]: "), line.get_slice(", then ", 1), "one bit apart reads differently: " + line)


func test_a_bug_that_starts_late_is_named_at_its_tick() -> void:
	# The first draws are clean, so the ring of kept states has wrapped when the bug starts.
	var sim := LateDraw.new()
	assert_string_starts_with(SyncTest.run(sim, inputs(100), 7), "tick 50: .balls[1].v: ")
