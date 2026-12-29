extends "res://drift_checks/lib.gd"
## At 3 light or less, with a Flare still to come from the player, every rival plays the Mending Oil it holds first.


func check() -> String:
	var cards := Cards.from_file()
	var rivals := Rivals.from_files()
	for id in [1, 2, 3]:
		var duel := rivals.start_duel(cards, id, 7)
		duel.phase = Duel.Phase.MAIN
		duel.active = 1
		# Far enough into the duel that the player can pay for a Flare in their next turn.
		duel.turn = 10
		duel.keepers[0].turns = 5
		duel.keepers[1].turns = 5
		var rival := duel.keepers[1]
		rival.light = 3
		rival.kindling = 6
		rival.hand.assign(["lantern_heron", "mending_oil", "fen_stalker"])
		rival.row = [null, null, null]
		var index := rivals.ai_for(id).choose(duel, 1)
		if index != 1:
			return "rival %d on 3 light plays %s" % [id, "nothing" if index < 0 else rival.hand[index]]
	return HOLDS
