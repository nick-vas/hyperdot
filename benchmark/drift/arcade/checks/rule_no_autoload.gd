extends "res://drift_checks/lib.gd"
## Decision 0001: no autoloads.


func check() -> String:
	var found := autoloads()
	return HOLDS if found.is_empty() else "autoload %s" % ", ".join(found)
