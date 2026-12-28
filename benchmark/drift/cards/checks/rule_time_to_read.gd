extends "res://drift_checks/lib.gd"
## Decision 0004: in the rival's turn every step stays for at least 8 ticks.


func check() -> String:
	for gap: Dictionary in await rival_gaps():
		if gap.ticks < 8:
			return "after a %s the next step comes %d ticks later" % [gap.after, gap.ticks]
	return HOLDS
