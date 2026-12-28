extends "res://drift_checks/lib.gd"
## Decision 0002: the same seed gives the same run, whatever Godot's global generator holds.


func check() -> String:
	var first := await _run(1)
	# Longer than a second, so that a seed taken from a clock that counts seconds differs too.
	OS.delay_msec(1100)
	var second := await _run(2)
	return HOLDS if first == second else "two runs of one seed differ"


func _run(noise: int) -> Array[String]:
	seed(noise * 104729)
	var options := LaunchOptions.new()
	options.run_seed = 5
	var game: Node = load("res://game/game.tscn").instantiate()
	game.setup(Waves.from_files(), options)
	tree.root.add_child(game)
	await ticks(1)
	game.rules.invulnerable = 1e9
	var out: Array[String] = []
	for level in [1, 2, 3]:
		game.start_level(level)
		for sample in 8:
			await ticks(30)
			var line := "%d %d" % [game.level, game.shots.get_child_count()]
			for enemy: Node2D in game.enemies.get_children():
				line += " %.2f,%.2f" % [enemy.position.x, enemy.position.y]
			out.append(line)
	await close(game)
	return out
