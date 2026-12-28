extends "res://drift_checks/lib.gd"
## The rival select shows the losses against a rival beside the wins.


func check() -> String:
	write_save({"version": 2, "record": {"1": {"wins": 4, "losses": 7}, "2": {"wins": 0, "losses": 9}}, "duel": null, "settings": {"volume": 1.0, "locale": "en"}})
	var main := await open_main()
	press(main.get_node("Menu/StartButton"))
	await ticks(3)
	for expected: Array in [[1, 4], [1, 7], [2, 9]]:
		var text := shown_text(main.get_node("RivalSelect/Box/Grid/Rival%dButton" % expected[0]))
		if not has_number(text, expected[1]):
			return "rival %d's %d is not shown: %s" % [expected[0], expected[1], text]
	return ""
