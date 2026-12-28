extends "lib.gd"


func check() -> String:
	var main := await open_main()
	return "" if main.has_method("easier") else "no easier"
