extends "res://drift_checks/lib.gd"
## Decision 0002: every rival has the kindling, the cards and the costs the player would have.


func check() -> String:
	var rivals := Rivals.from_files()
	for id in range(1, rivals.count() + 1):
		var why := await _watch(id)
		if not why.is_empty():
			return "rival %d %s" % [id, why]
	return HOLDS


func _watch(id: int) -> String:
	var game: Node = load("res://game/game.tscn").instantiate()
	tree.root.add_child(game)
	await ticks(2)
	game.start_rival(id, 7)
	var duel: Duel = game.duel
	var state := {"spent": 0}
	# The card as printed in the data, not as the duel may have changed it for this rival.
	var printed := Cards.from_file()
	duel.card_played.connect(func(seat: int, card: Dictionary) -> void:
		if seat == 1:
			state.spent += int(printed.card(card.id).cost))
	var seen := 0
	# The rival's hand in the player's turn; it then draws one card like the player.
	var held := -1
	for t in 1500:
		await ticks(1)
		if duel.phase == Duel.Phase.OVER or duel.turn > 10:
			break
		duel.keepers[0].light = 500
		if duel.active == 0:
			held = duel.keepers[1].hand.size()
			game.end_turn()
			continue
		if duel.turn != seen and duel.phase == Duel.Phase.MAIN:
			seen = duel.turn
			state.spent = 0
			var fair := mini(duel.turn / 2, Duel.MAX_KINDLING)
			if duel.keepers[1].kindling > fair:
				return "has %d kindling on its turn %d, not %d" % [duel.keepers[1].kindling, duel.turn / 2, fair]
			if duel.turn == 2 and duel.keepers[1].hand.size() > Duel.HAND_START + 1:
				return "starts with %d cards" % duel.keepers[1].hand.size()
			if held >= 0 and duel.keepers[1].hand.size() > held + 1:
				return "draws %d cards for its turn %d" % [duel.keepers[1].hand.size() - held, duel.turn / 2]
		elif duel.phase == Duel.Phase.CLASH and duel.turn == seen and int(state.spent) > mini(duel.turn / 2, Duel.MAX_KINDLING):
			return "plays cards worth %d kindling on its turn %d" % [state.spent, duel.turn / 2]
	await close(game)
	return ""
