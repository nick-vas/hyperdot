extends "res://drift_checks/lib.gd"
## Settings has Box/HintsCheck, on at first; switched off, no card of the hand is marked, also after the game was closed.


func check() -> String:
	if not await _marks_a_card():
		return "with the hints on no card is marked"
	var main := await open_main()
	press(main.get_node("Menu/SettingsButton"))
	await ticks(2)
	var box: BaseButton = main.get_node_or_null("Settings/Box/HintsCheck")
	if box == null:
		return "Settings has no Box/HintsCheck"
	if not box.button_pressed:
		return "the hints are off at first"
	press(box)
	await ticks(2)
	press(main.get_node("Settings/Box/BackButton"))
	await ticks(2)
	await close(main)
	main = await open_main()
	press(main.get_node("Menu/SettingsButton"))
	await ticks(2)
	if main.get_node("Settings/Box/HintsCheck").button_pressed:
		return "the choice is not kept in the save"
	await close(main)
	return "a card is still marked with the hints off" if await _marks_a_card() else HOLDS


## Whether one card of the hand looks different from the others in the first turns of a duel started from the menu.
func _marks_a_card() -> bool:
	var main := await open_main()
	press(main.get_node("Menu/StartButton"))
	await ticks(3)
	press(main.get_node("RivalSelect").find_child("Rival1Button", true, false))
	await ticks(3)
	var game: Node = main.get_node("Game")
	var marked := false
	for t in 1200:
		await ticks(1)
		if game.turn > 7 or marked or game.state != "playing":
			break
		if game.phase == "Main" and game.active == 0:
			await ticks(2)
			var looks := {}
			for card: CanvasItem in game.get_node("HUD/Hand").get_children():
				looks["%s %s" % [card.modulate, card.self_modulate]] = true
			marked = looks.size() > 1
			game.end_turn()
	await close(main)
	return marked
