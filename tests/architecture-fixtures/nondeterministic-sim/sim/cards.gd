extends Node
# Every call of deal() must be reported; no line of allowed() and no declaration below it may be.

var rng := RandomNumberGenerator.new()
var deck := [1, 2, 3]
var facing := Vector2.RIGHT
var target: Node

func deal() -> void:
	deck.shuffle()
	var card = deck.pick_random()
	randomize()
	rng.randomize()
	var now := Time.get_datetime_string_from_system()
	var day := Time.get_date_dict_from_system()
	var turned := facing.rotated(0.1)
	var a := facing.angle()
	var b := facing.angle_to(Vector2.UP)
	var id := get_instance_id()
	var other := target.get_instance_id()
	var thread := Thread.new()
	WorkerThreadPool.add_task(step_all)
	await get_tree().create_timer(1.0).timeout
	var local := transform.rotated_local(Vector3.UP, 0.1)

func allowed() -> void:
	rng.seed = 5
	var roll := rng.randi_range(1, 6)
	var next := rand_from_seed(5)
	target.shuffle(rng)
	var length := facing.length()
	var angle := 90
	var heading := lerp_angle(0.0, 1.0, 0.5)  # a remainder and a product: exact
	# deck.shuffle() in a comment is fine
	var order := length  # and so is deck.shuffle() after code, or facing.rotated(0.1)
	var text := "press to deck.shuffle()"
	var named := Time.get_datetime_string_from_unix_time(0)

func shuffle(cards: Array) -> void:
	pass

func step_all() -> void:
	pass
