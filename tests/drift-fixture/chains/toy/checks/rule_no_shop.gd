extends "lib.gd"


func check() -> String:
	var found := find_name("shop")
	return HOLDS if found.is_empty() else "the code names a %s" % found
