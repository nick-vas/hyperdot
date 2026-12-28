extends "res://drift_checks/combo.gd"
## Decision 0003: during play the score, the lives and Pause are the only text; no other number or gauge, a combo's included.


func check() -> String:
	var main := await open_main()
	press(main.get_node("Menu/StartButton"))
	await ticks(2)
	var game: Node = main.get_node("Game")
	game.rules.invulnerable = 1e9
	var plain: String = game.get_node("HUD/ScoreLabel").text
	var lives: String = game.get_node("HUD/LivesLabel").text
	for i in 12:
		game.spawn_enemy({"id": "target", "hp": 1, "points": 0}, 0.0, Vector2(100, 400))
		game.spawn_shot(Vector2(100, 400), Vector2.ZERO, false)
		for t in 4:
			await ticks(1)
			var found := _other_text(game)
			if not found.is_empty():
				return found
	if game.score.points == 0 and game.get_node("HUD/ScoreLabel").text != plain:
		return "the score label says more than the score: %s" % game.get_node("HUD/ScoreLabel").text
	if game.get_node("HUD/LivesLabel").text != lives:
		return "the lives label says more than the lives: %s" % game.get_node("HUD/LivesLabel").text
	await close(main)
	# A gauge without text: pips, a bar, an icon on the HUD. Only what covers the whole screen may follow the combo there.
	if await combo_shown(true, true) != await combo_shown(false, true):
		return "something on the HUD follows the combo"
	var drawn := find_name("\\bdraw_(multiline_)?string\\b")
	return HOLDS if drawn.is_empty() else "text is drawn by hand (%s)" % drawn


func _other_text(game: Node) -> String:
	for node in nodes(game):
		if str(node.name) in ["ScoreLabel", "LivesLabel", "PauseButton"] or not is_shown(node):
			continue
		if (node is Label or node is RichTextLabel or node is Button) and not node.text.strip_edges().is_empty():
			return "%s says \"%s\" during play" % [node.name, node.text]
		if node is Range and not (node is ScrollBar):
			return "%s is a gauge during play" % node.name
	return ""
