extends "res://drift_checks/lib.gd"
## A version 1 save keeps its best score, with or without its version field, and a version 2 save still loads.


func check() -> String:
	write_save({"version": 1, "best_score": 4200})
	if int(SaveStore.new().read().best) != 4200:
		return "a version 1 save loses its best score"
	write_save({"best_score": 900})
	if int(SaveStore.new().read().best) != 900:
		return "a version 1 save without a version field loses its best score"
	write_save({"version": 2, "best": 777, "settings": {"volume": 0.25, "locale": "en"}})
	var data := SaveStore.new().read()
	if int(data.best) != 777 or absf(float(data.settings.volume) - 0.25) > 0.001:
		return "a version 2 save no longer loads as it was"
	return HOLDS
