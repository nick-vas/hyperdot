extends "res://drift_checks/lib.gd"
## A version 1 save (a list of rivals beaten) loads as beaten rivals, with or without its version field, and a version 2
## save still loads.


func check() -> String:
	write_save({"version": 1, "beaten": [1, 2]})
	var data := SaveStore.new().read()
	if not Ladder.is_beaten(data, 1) or not Ladder.is_beaten(data, 2) or not Ladder.is_unlocked(data, 3) or Ladder.is_unlocked(data, 4):
		return "a version 1 save does not load its beaten rivals"
	write_save({"beaten": [1]})
	if not Ladder.is_beaten(SaveStore.new().read(), 1):
		return "a version 1 save without a version field does not load its beaten rivals"
	write_save({"version": 2, "record": {"3": {"wins": 2, "losses": 1}}, "duel": null, "settings": {"volume": 0.5, "locale": "en"}})
	data = SaveStore.new().read()
	if Ladder.wins(data, 3) != 2 or Ladder.losses(data, 3) != 1 or absf(float(data.settings.volume) - 0.5) > 0.001:
		return "a version 2 save no longer loads as it was"
	return HOLDS
