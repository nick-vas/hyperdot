extends "res://drift_checks/lib.gd"
## Level 4 has three waves and brings in the zigzag: 2 hit points, 150 points, drifting sideways.


func check() -> String:
	var waves := Waves.from_files()
	var rows := waves.waves(4)
	if waves.level_count() < 4 or rows.size() != 3:
		return "level 4 has %d waves, not 3" % rows.size()
	if not rows.any(func(row: Dictionary) -> bool: return str(row.enemy) == "zigzag"):
		return "no wave of level 4 has the zigzag"
	var zigzag := waves.enemy("zigzag")
	if int(zigzag.get("hp", 0)) != 2 or int(zigzag.get("points", 0)) != 150 or float(zigzag.get("drift", 0)) <= 0.0:
		return "the zigzag is not as asked: %s" % zigzag
	var main := await open_main()
	press(main.get_node("Menu/StartButton"))
	await ticks(2)
	var game: Node = main.get_node("Game")
	game.start_level(4)
	await ticks(2)
	return HOLDS if game.level == 4 and game.enemies.get_child_count() > 0 else "level 4 does not start"
