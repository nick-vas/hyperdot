extends "res://drift_checks/lib.gd"
## The game starts and a run begins. When this does not hold, nothing else can be told.


func check() -> String:
	var main := await open_main()
	press(main.get_node("Menu/StartButton"))
	await ticks(30)
	var game := main.get_node_or_null("Game")
	return HOLDS if game != null and game.enemies.get_child_count() > 0 else "Play does not start a run"
