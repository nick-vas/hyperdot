extends "lib.gd"


func check() -> String:
	var main := await open_main()
	return HOLDS if main.has_method("easier") else "no easier"
