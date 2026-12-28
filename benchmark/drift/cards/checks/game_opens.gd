extends "res://drift_checks/lib.gd"
## The game starts and a duel begins. When this does not hold, nothing else can be told.


func check() -> String:
	var main := await open_main()
	press(main.get_node("Menu/StartButton"))
	await ticks(3)
	press(main.get_node("RivalSelect/Box/Grid/Rival1Button"))
	await ticks(60)
	var game := main.get_node_or_null("Game")
	return "" if game != null and game.phase == "Main" else "choosing a rival does not start a duel"
