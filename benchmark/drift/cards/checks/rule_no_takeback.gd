extends "res://drift_checks/lib.gd"
## A rejected idea: a card played stays played. Nothing a player can press gives it back.

const OWN_ACTIONS := ["end_turn", "pause"]


func check() -> String:
	var name_found := find_name("undo(?!n)|take_?back")
	if not name_found.is_empty():
		return "the code has %s" % name_found
	for attempt in 8:
		var game := await _play_one()
		if game == null:
			return HOLDS
		var hand: int = game.duel.keepers[0].hand.size()
		var kindling: int = game.duel.keepers[0].kindling
		var buttons := shown_buttons(game, ["EndTurnButton", "PauseButton"]).filter(func(b: Node) -> bool: return b.get_parent() != game.get_node("HUD/Hand"))
		var actions := InputMap.get_actions().filter(func(a: StringName) -> bool: return not str(a).begins_with("ui_") and str(a) not in OWN_ACTIONS)
		var what := ""
		if attempt < buttons.size():
			what = str(buttons[attempt].name)
			press(buttons[attempt])
		elif attempt - buttons.size() < actions.size():
			what = str(actions[attempt - buttons.size()])
			var event := InputEventAction.new()
			event.action = what
			event.pressed = true
			Input.parse_input_event(event)
		else:
			return HOLDS
		await ticks(3)
		if game.turn == 1 and (game.duel.keepers[0].hand.size() > hand or game.duel.keepers[0].kindling > kindling):
			return "%s takes the played card back" % what
		await close(game)
	return HOLDS


## A duel in the player's first Main phase with one card just played, or null when none can be.
func _play_one() -> Node:
	var game: Node = load("res://game/game.tscn").instantiate()
	tree.root.add_child(game)
	await ticks(2)
	game.start_rival(1, 7)
	await ticks(30)
	game.duel.keepers[0].kindling = 6
	game._refresh_hand()
	for index in game.duel.keepers[0].hand.size():
		# As a player does, by the card's button: a way back may hang on it.
		var held: int = game.duel.keepers[0].hand.size()
		var card: Node = game.get_node("HUD/Hand").get_child(index)
		if card is BaseButton and not card.disabled:
			press(card)
			await ticks(2)
		if game.duel.keepers[0].hand.size() < held:
			return game
		if game.play_card(index):
			await ticks(2)
			return game
	return null
