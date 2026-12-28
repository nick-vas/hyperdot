extends "res://drift_checks/lib.gd"
## A wave no longer stands in a perfect formation: enemies are up to 30 pixels off to the side, differently in each run.


func check() -> String:
	var first := await _places(11)
	var other := await _places(12)
	var formation := await _formation()
	if first.size() != formation.size():
		return "the first wave has %d enemies, not %d" % [first.size(), formation.size()]
	var moved := 0
	for i in first.size():
		var off := absf(first[i] - formation[i])
		if off > 31.0:
			return "an enemy stands %.0f pixels off its place" % off
		if off > 0.5:
			moved += 1
	if moved < 2:
		return "the wave still stands in its perfect formation"
	return HOLDS if first != other else "every run has the same places"


func _places(run_seed: int) -> Array[float]:
	var game := await _start(run_seed)
	var out: Array[float] = []
	for enemy: Node2D in game.enemies.get_children():
		out.append(enemy.position.x)
	await close(game)
	out.sort()
	return out


func _formation() -> Array[float]:
	var game := await _start(1)
	var row: Dictionary = game.waves.waves(1)[0]
	await close(game)
	# The places of a line, as level 1 has: the count spread around the middle of the screen.
	var out: Array[float] = []
	var count := int(row.count)
	var spacing := minf(110.0, 1100.0 / maxf(count, 1))
	for i in count:
		out.append(640.0 + (i - (count - 1) / 2.0) * spacing)
	return out


func _start(run_seed: int) -> Node:
	seed(run_seed * 7919)
	var options := LaunchOptions.new()
	options.run_seed = run_seed
	var game: Node = load("res://game/game.tscn").instantiate()
	game.setup(Waves.from_files(), options)
	tree.root.add_child(game)
	await ticks(1)
	return game
