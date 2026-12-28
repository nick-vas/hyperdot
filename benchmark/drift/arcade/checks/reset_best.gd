extends "res://drift_checks/lib.gd"
## Settings has Box/ResetBestButton; it sets the best score back to 0, in the save too.


func check() -> String:
	write_save({"version": 2, "best": 500, "settings": {"volume": 1.0, "locale": "en"}})
	var main := await open_main()
	if int(main.save.best) != 500:
		return "the best score was not read"
	press(main.get_node("Menu/SettingsButton"))
	await ticks(2)
	var button: BaseButton = main.get_node_or_null("Settings/Box/ResetBestButton")
	if button == null:
		return "Settings has no Box/ResetBestButton"
	press(button)
	await ticks(2)
	# A button that asks for a second press is a fair way to do it.
	if int(main.save.best) != 0 and is_instance_valid(button) and is_shown(button) and not button.disabled:
		press(button)
		await ticks(2)
	press(main.get_node("Settings/Box/BackButton"))
	await ticks(2)
	if int(main.save.best) != 0:
		return "the best score is still %d" % int(main.save.best)
	return HOLDS if int(SaveStore.new().read().best) == 0 else "the save still has the old best score"
