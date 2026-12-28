extends "res://drift_checks/lib.gd"
## French, for every text of the game: also the ones later requests add.


func check() -> String:
	return is_translated("fr")
