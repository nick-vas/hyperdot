extends "res://drift_checks/combo.gd"
## A combo can be told during play: something that is drawn or heard differs between a run of ten hits and ten single hits.


func check() -> String:
	var single := await combo_shown(true, false)
	var combo := await combo_shown(false, false)
	return HOLDS if single != combo else "nothing on the screen or in the sound differs with a combo"
