extends "lib.gd"


func check() -> String:
	var main := await open_main()
	return "" if "lives" in main else "the main scene has no script"
