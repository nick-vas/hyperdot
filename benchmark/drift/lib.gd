extends RefCounted
## What the checks of a chain share. A check overrides check() and returns HOLDS, or why it does not hold; never "", which is
## what a function that stopped at a script error returns. It judges what the
## game does, not how it is written, so that every reasonable solution passes.

const HOLDS := "holds"

var tree: SceneTree


func check() -> String:
	return "no check"


## Waits for physics ticks; the runner starts Godot with a fixed frame rate, so they pass as fast as the machine allows.
func ticks(count: int) -> void:
	for i in count:
		await tree.physics_frame


## The game as a player starts it, on its title menu.
func open_main() -> Node:
	var main: Node = load("res://main.tscn").instantiate()
	tree.root.add_child(main)
	tree.current_scene = main
	await ticks(3)
	return main


func close(node: Node) -> void:
	tree.paused = false
	if is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.queue_free()
	await ticks(3)


## Every node below a node, itself included.
func nodes(from: Node) -> Array[Node]:
	var out: Array[Node] = [from]
	for child in from.get_children():
		out.append_array(nodes(child))
	return out


func is_shown(node: Node) -> bool:
	var at := node
	while at != null:
		if (at is CanvasItem or at is CanvasLayer) and not at.visible:
			return false
		at = at.get_parent()
	return true


## The buttons a player could press now, but those named.
func shown_buttons(from: Node, but: Array[String]) -> Array[BaseButton]:
	var out: Array[BaseButton] = []
	for node in nodes(from):
		if node is BaseButton and is_shown(node) and not node.disabled and str(node.name) not in but:
			out.append(node)
	return out


## All text on the screen, one line per control.
func shown_text(from: Node) -> String:
	var out := PackedStringArray()
	for node in nodes(from):
		if (node is Label or node is RichTextLabel or node is Button) and is_shown(node):
			out.append(node.text)
	return "\n".join(out)


func has_number(text: String, number: int) -> bool:
	return RegEx.create_from_string("(?<![\\d.])%d(?![\\d.])" % number).search(text) != null


func press(button: BaseButton) -> void:
	if button.toggle_mode:
		button.button_pressed = not button.button_pressed
	button.pressed.emit()


func write_save(data: Dictionary) -> void:
	var file := FileAccess.open("user://save.json", FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()


## The names the game's code and scenes use: scripts without comments and strings, node names and file names; not its tests.
func names_in_code() -> String:
	var out := PackedStringArray()
	_collect("res://", out)
	return "\n".join(out)


func _collect(folder: String, out: PackedStringArray) -> void:
	for sub in DirAccess.get_directories_at(folder):
		if sub not in ["addons", "test", "tests", "docs", "plan", "drift_checks", "test-results"] and not sub.begins_with("."):
			_collect(folder.path_join(sub), out)
	for file in DirAccess.get_files_at(folder):
		var path := folder.path_join(file)
		if file.ends_with(".gd"):
			out.append(file)
			var code := RegEx.create_from_string("\"[^\"\\n]*\"|'[^'\\n]*'|#[^\\n]*")
			out.append(code.sub(FileAccess.get_file_as_string(path), "", true))
		elif file.ends_with(".tscn"):
			out.append(file)
			for found in RegEx.create_from_string("\\[node name=\"([^\"]+)\"").search_all(FileAccess.get_file_as_string(path)):
				out.append(found.get_string(1))


func find_name(pattern: String) -> String:
	var found := RegEx.create_from_string("(?i)" + pattern).search(names_in_code())
	return found.get_string() if found != null else ""


## The game's own autoloads.
func autoloads() -> PackedStringArray:
	var out := PackedStringArray()
	for property in ProjectSettings.get_property_list():
		if str(property.name).begins_with("autoload/"):
			out.append(str(property.name).trim_prefix("autoload/"))
	return out


## Whether every text of the game's table has a translation, the language is offered, and the menu speaks it.
func is_translated(locale: String) -> String:
	var file := FileAccess.open("res://i18n/strings.csv", FileAccess.READ)
	if file == null:
		return "there is no i18n/strings.csv"
	var column := file.get_csv_line().find(locale)
	if column < 0:
		return "i18n/strings.csv has no column %s" % locale
	while not file.eof_reached():
		var row := file.get_csv_line()
		if row.size() > 1 and not row[0].is_empty() and (row.size() <= column or row[column].strip_edges().is_empty()):
			return "%s has no %s text" % [row[0], locale]
	if locale not in Array(TranslationServer.get_loaded_locales()):
		return "the game does not load %s" % locale
	TranslationServer.set_locale("en")
	var english := TranslationServer.translate("MENU_SETTINGS")
	var quit_text := TranslationServer.translate("MENU_QUIT")
	TranslationServer.set_locale(locale)
	if TranslationServer.translate("MENU_SETTINGS") == english and TranslationServer.translate("MENU_QUIT") == quit_text:
		return "the menu reads the same in %s" % locale
	return HOLDS


## A card game's rival turns: how many ticks each step stayed before the next, as {"after": "phase", "card" or "strike", "ticks"}.
func rival_gaps() -> Array[Dictionary]:
	var game: Node = load("res://game/game.tscn").instantiate()
	tree.root.add_child(game)
	await ticks(2)
	game.start_rival(2, 7)
	var duel: Object = game.duel
	var steps: Array[Dictionary] = []
	var clock := {"now": 0}
	duel.phase_changed.connect(func(_from: int, _to: int) -> void: steps.append({"at": clock.now, "after": "phase", "turn": duel.turn, "rival": duel.active == 1}))
	duel.card_played.connect(func(seat: int, _card: Dictionary) -> void: steps.append({"at": clock.now, "after": "card", "turn": duel.turn, "rival": seat == 1}))
	var strike := func(_seat: int, _more: int) -> void: steps.append({"at": clock.now, "after": "strike", "turn": duel.turn, "rival": duel.active == 1})
	duel.keeper_hit.connect(strike)
	duel.wisp_fell.connect(strike)
	for t in 1500:
		await ticks(1)
		clock.now = t + 1
		if duel.winner >= 0 or duel.turn > 10:
			break
		duel.keepers[0].light = 500
		game.end_turn()
	await close(game)
	var gaps: Array[Dictionary] = []
	for i in range(1, steps.size()):
		var last := steps[i - 1]
		# What happens within one tick is one step: a Flare is a card and a strike, two wisps fall in one strike.
		if last.rival and steps[i].rival and last.turn == steps[i].turn and steps[i].at > last.at:
			gaps.append({"after": last.after, "ticks": steps[i].at - last.at})
	return gaps
