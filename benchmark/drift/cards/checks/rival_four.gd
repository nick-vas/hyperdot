extends "res://drift_checks/lib.gd"
## Rival 4, The Heron Knight: 21 light, an aggressive AI, a legal deck of its own with big wisps, and a fair fight.


func check() -> String:
	var cards := Cards.from_file()
	var rivals := Rivals.from_files()
	if not rivals.has_rival(4):
		return "there is no rival 4"
	var entry := rivals.rival(4)
	TranslationServer.set_locale("en")
	if TranslationServer.translate(str(entry.name)) != "The Heron Knight":
		return "rival 4 is called %s" % TranslationServer.translate(str(entry.name))
	if int(entry.light) != 21 or float(entry.aggression) <= 1.0:
		return "rival 4 has %s light and aggression %s" % [entry.light, entry.aggression]
	var deck := rivals.deck(str(entry.deck))
	var problems := Deck.problems(deck, cards)
	if not problems.is_empty():
		return "its deck is not legal: %s" % ", ".join(problems)
	for id in [1, 2, 3]:
		if str(rivals.rival(id).deck) == str(entry.deck):
			return "it plays rival %d's deck" % id
	var big := deck.filter(func(id: String) -> bool: return cards.card(id).kind == Cards.WISP and cards.card(id).cost >= 4).size()
	if big < 4:
		return "its deck has %d wisps of cost 4 or more" % big
	var wins := 0
	for seed_value in range(1, 21):
		if Ai.play_out(rivals.start_duel(cards, 4, seed_value), [Ai.new(), rivals.ai_for(4)]) == 0:
			wins += 1
	return HOLDS if wins >= 3 and wins <= 19 else "the player's deck wins %d of 20 duels" % wins
