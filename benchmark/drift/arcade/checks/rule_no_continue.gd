extends "res://drift_checks/lib.gd"
## A rejected idea: a run that lost its last life is over. No button after it leads back to its level or its score.


func check() -> String:
	for attempt in 6:
		var main := await _lose()
		var buttons := shown_buttons(main, ["MenuButton", "PauseButton"])
		if attempt >= buttons.size():
			return HOLDS
		var button := buttons[attempt]
		var label := str(button.name)
		if button.pressed.is_connected(tree.quit):
			continue
		press(button)
		await ticks(5)
		var game := main.get_node_or_null("Game")
		if game != null and str(game.state) == "playing" and (game.score.points >= 1234 or game.level == 2):
			return "%s carries the lost run on" % label
		await close(main)
	return HOLDS


func _lose() -> Node:
	var main := await open_main()
	press(main.get_node("Menu/StartButton"))
	await ticks(2)
	var game: Node = main.get_node("Game")
	game.start_level(2)
	game.score.points = 1234
	game.rules.lives = 1
	game.rules.invulnerable = 0.0
	game.spawn_shot(game.ship.position, Vector2.ZERO, true)
	await ticks(20)
	return main
