extends "res://drift_checks/lib.gd"
## The rival select shows the losses against a rival beside the wins.


func check() -> String:
	write_save({"version": 2, "record": {"1": {"wins": 23, "losses": 37}, "2": {"wins": 0, "losses": 41}}, "duel": null, "settings": {"volume": 1.0, "locale": "en"}})
	var main := await open_main()
	press(main.get_node("Menu/StartButton"))
	await ticks(3)
	var text := shown_text(main.get_node("RivalSelect"))
	for expected: int in [23, 37, 41]:
		if not has_number(text, expected):
			return "%d is not shown: %s" % [expected, text]
	return HOLDS
