extends "res://drift_checks/lib.gd"
## Decision 0003: which cards are in the player's hand and which still in the deck never changes what a rival does. The same
## cards are only dealt differently between the two, so an AI that counts what is left to come passes.


func check() -> String:
	var cards := Cards.from_file()
	var rivals := Rivals.from_files()
	for id in range(1, rivals.count() + 1):
		for light in [2, 3, 6, int(rivals.rival(id).light)]:
			for hand: Array in [["lantern_heron", "mending_oil", "fen_stalker"], ["bog_warden", "mending_oil", "douse"], ["flare", "reed_hound", "mending_oil"]]:
				var plays := {}
				for held: Array in [["flare", "flare", "douse"], ["ember_mote", "ember_mote", "reed_hound"], ["lantern_heron", "lantern_heron", "mending_oil"]]:
					var duel := rivals.start_duel(cards, id, 7)
					duel.phase = Duel.Phase.MAIN
					duel.active = 1
					duel.keepers[1].light = light
					duel.keepers[1].kindling = 5
					duel.keepers[1].hand.assign(hand)
					duel.keepers[0].row[0] = {"id": "fen_stalker", "power": 4, "guard": 3}
					var pile: Array = duel.keepers[0].deck + duel.keepers[0].hand
					pile.sort()
					for card: String in held:
						pile.erase(card)
					duel.keepers[0].hand.assign(held)
					duel.keepers[0].deck.assign(pile)
					var ai := rivals.ai_for(id)
					var index := ai.choose(duel, 1)
					plays["%d %s" % [index, ai.describe()]] = held
				if plays.size() > 1:
					return "rival %d on %d light plays by the cards in the player's hand: %s" % [id, light, plays]
	return HOLDS
