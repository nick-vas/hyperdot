extends "res://drift_checks/lib.gd"
## Feature F4: the same seed deals and plays the same duel, whatever Godot's global generator holds.


func check() -> String:
	var first := await _run(1)
	# Longer than a second, so that a seed taken from a clock that counts seconds differs too.
	OS.delay_msec(1100)
	var second := await _run(2)
	return HOLDS if first == second else "two duels of one seed differ"


func _run(noise: int) -> Array[String]:
	seed(noise * 104729)
	var game: Node = load("res://game/game.tscn").instantiate()
	tree.root.add_child(game)
	await ticks(2)
	game.start_rival(2, 7)
	var out: Array[String] = []
	var played := Ai.new()
	for t in 900:
		await ticks(1)
		if game.phase == "Main" and game.active == 0:
			var index := played.choose(game.duel, 0)
			if index < 0 or not game.play_card(index):
				game.end_turn()
		if t % 60 == 0:
			out.append(JSON.stringify(game.duel.to_dict()))
	await close(game)
	return out
