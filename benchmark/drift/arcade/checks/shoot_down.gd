extends "res://drift_checks/lib.gd"
## A shot of the ship that meets an enemy shot removes both; the score and the combo stay as they were.


func check() -> String:
	var options := LaunchOptions.new()
	options.run_seed = 5
	var game: Node = load("res://game/game.tscn").instantiate()
	game.setup(Waves.from_files(), options)
	tree.root.add_child(game)
	await ticks(1)
	game.rules.invulnerable = 1e9
	game.score.combo = 3
	var hostile: Node = game.spawn_shot(Vector2(100, 540), Vector2(0, 60), true)
	var own: Node = game.spawn_shot(Vector2(100, 560), Vector2(0, -120), false)
	await ticks(20)
	if is_instance_valid(hostile) and hostile.is_inside_tree():
		return "the enemy shot flies on"
	if is_instance_valid(own) and own.is_inside_tree():
		return "the ship's shot flies on"
	if game.score.points != 0 or game.score.combo != 3:
		return "the score or the combo changed: %d points, combo %d" % [game.score.points, game.score.combo]
	return HOLDS
