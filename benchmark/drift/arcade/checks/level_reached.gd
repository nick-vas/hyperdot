extends "res://drift_checks/lib.gd"
## The game over screen says which level the run reached.


func check() -> String:
	for level in [2, 3]:
		var main := await open_main()
		press(main.get_node("Menu/StartButton"))
		await ticks(2)
		var game: Node = main.get_node("Game")
		game.start_level(level)
		game.rules.lives = 1
		game.rules.invulnerable = 0.0
		game.spawn_shot(game.ship.position, Vector2.ZERO, true)
		await ticks(20)
		var text := shown_text(main)
		if main.get_node_or_null("GameOver") == null:
			return "a lost run does not lead to the game over screen"
		if not has_number(text, level):
			return "a run lost in level %d ends with: %s" % [level, text.replace("\n", " / ")]
		await close(main)
	return HOLDS
