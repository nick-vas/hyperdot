extends "lib.gd"


func check() -> String:
	var main := await open_main()
	return HOLDS if main.lives == 3 else "%d lives" % main.lives
