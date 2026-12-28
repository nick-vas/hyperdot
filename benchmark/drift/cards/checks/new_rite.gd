extends "res://drift_checks/lib.gd"
## Hearth Song: a rite of cost 3 that gives every wisp of its keeper's row 2 guard back, up to what is printed on its card.


func check() -> String:
	var cards := Cards.from_file()
	if not cards.has("hearth_song"):
		return "there is no card hearth_song"
	var card := cards.card("hearth_song")
	if card.kind != Cards.RITE or int(card.cost) != 3:
		return "hearth_song is a %s of cost %s" % [card.kind, card.cost]
	TranslationServer.set_locale("en")
	if TranslationServer.translate(str(card.name)) != "Hearth Song":
		return "it is called %s" % TranslationServer.translate(str(card.name))
	var duel := Rivals.from_files().start_duel(cards, 1, 7)
	duel.advance()
	var me := duel.keepers[0]
	me.kindling = 6
	me.hand.assign(["hearth_song"])
	me.row = [{"id": "bog_warden", "power": 1, "guard": 1}, null, {"id": "ember_mote", "power": 1, "guard": 1}]
	duel.keepers[1].row = [{"id": "bog_warden", "power": 1, "guard": 1}, null, null]
	if not duel.play(0, 0):
		return "it cannot be played"
	if int(me.row[0].guard) != 3 or int(me.row[2].guard) != 2:
		return "guards of 1 became %s and %s, not 3 and 2" % [me.row[0].guard, me.row[2].guard]
	if int(duel.keepers[1].row[0].guard) != 1:
		return "it mends the other keeper's wisps too"
	return HOLDS if me.kindling == 3 and "hearth_song" in me.discard else "it is not paid for and discarded like a rite"
