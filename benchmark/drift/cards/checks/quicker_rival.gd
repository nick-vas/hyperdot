extends "res://drift_checks/lib.gd"
## The rival's turn takes less time than before: after a phase (9 ticks), a card (11) or a strike (10) the next step is sooner.


func check() -> String:
	var gaps := await rival_gaps()
	if gaps.is_empty():
		return "the rival took no turn"
	for gap: Dictionary in gaps:
		if gap.ticks < {"phase": 9, "card": 11, "strike": 10}[gap.after]:
			return HOLDS
	return "no step of the rival's turn is quicker than before"
