@tool
extends EditorPlugin
## Drives the dock in a real editor against mock_api.py. Each check is one line: "ok" or "FAIL", then its name.

const ChatDock := preload("res://addons/hyperdot_dock/chat_dock.gd")
const Chats := preload("res://addons/hyperdot_dock/chats.gd")

const REPLY := "# Plan\n\nI changed **two** things in `project.godot:3`, see [the icon](icon.svg) and https://godotengine.org.\n\n- first *item*\n  - nested [x]\n1. one\n\n| Node | Size |\n|---|---|\n| Player | 16 |\n| Coin | 8 |\n\n```gdscript\nvar a := b[0] ** 2\n```\n> quoted\n\nDone, 2 * 3 * 4."

var _out := OS.get_environment("DOCK_TEST_OUT")
var _dock: ChatDock
var _log: FileAccess


func _enter_tree() -> void:
	if DisplayServer.get_name() == "headless":
		return
	_log = FileAccess.open(_out.path_join("checks.txt"), FileAccess.WRITE)
	_run.call_deferred()


func _run() -> void:
	await _until(func() -> bool: return get_tree().root.find_child("Hyperdot", true, false) != null)
	_dock = _find_dock(get_tree().root)
	await get_tree().create_timer(2.0).timeout
	var is_hidden_first := OS.get_environment("DOCK_TEST_PARTS") in ["hidden", "early"]
	if is_hidden_first:
		await get_tree().create_timer(3.0).timeout
		_check("the tab is closed", not _dock.is_visible_in_tree())
		_check("a closed dock starts nothing", _starts() == 0 and not _dock._was_shown, _starts())
	var tab: Node = _dock
	while tab and not tab.get_parent() is TabContainer:
		tab = tab.get_parent()
	if tab:
		var tabs := tab.get_parent() as TabContainer
		tabs.current_tab = tabs.get_tab_idx_from_control(tab)
	await get_tree().process_frame
	# Software drawing of the 3D view would take most of the computer.
	EditorInterface.set_main_screen_editor("2D")
	_check("the dock is shown", _dock.is_visible_in_tree())
	for part in OS.get_environment("DOCK_TEST_PARTS").split(","):
		await call("_test_" + part)
	_log.store_line("done")
	_log.flush()
	get_tree().quit()


func _find_dock(node: Node) -> ChatDock:
	if node is ChatDock:
		return node
	for child in node.get_children(true):
		var found := _find_dock(child)
		if found:
			return found
	return null


func _test_menus() -> void:
	await _until(func() -> bool: return not _dock._skills_menu.disabled)
	for kind: Array in [["DOCK_TEST_COMMANDS", _dock._commands_menu], ["DOCK_TEST_SKILLS", _dock._skills_menu]]:
		var offered := OS.get_environment(kind[0]).to_int()
		_check("all of Hyperdot's %s" % kind[1].text, offered > 0 and kind[1].get_popup().item_count == offered, [offered, kind[1].get_popup().item_count])
	_dock._prompt_box.text = "the main menu"
	_press(_dock._skills_menu, "look")
	_check("a skill goes before the draft", _dock._prompt_box.text == "/hyperdot:look the main menu", _dock._prompt_box.text)
	_dock._skills_menu.show_popup()
	await _shot("skills")
	_dock._skills_menu.get_popup().hide()
	_press(_dock._commands_menu, "shot")
	_check("another pick replaces it", _dock._prompt_box.text.begins_with("Run Hyperdot's shot command (pwsh -File ") and _dock._prompt_box.text.ends_with("-Json) the main menu"), _dock._prompt_box.text)
	_dock._prompt_box.text = ""


func _test_model() -> void:
	await _until(func() -> bool: return _dock._model_select.item_count > 1)
	_check("nothing is sent by opening the dock", not _dock._has_chat and not _dock._is_busy)
	await _say("FIRST")
	await _until(func() -> bool: return _dock._tokens_label.text != "")
	_check("tokens left are shown", _dock._tokens_label.text.ends_with("k tokens left"), _dock._tokens_label.text)
	_choose(_dock._model_select, "Haiku")
	_choose(_dock._effort_select, "High effort")
	await _say("SECOND")
	_choose(_dock._model_select, "Sonnet")
	_check("the effort stays with another model", _dock._effort_select.text == "High effort", _dock._effort_select.text)
	_choose(_dock._mode_select, "Allow all edits")
	await _say(_do("Write", {"file_path": _path("made.txt"), "content": "hi"}))
	_check("a new mode applies in the same chat", FileAccess.file_exists("res://made.txt") and not _dock._requests.is_waiting(), _transcript().right(200))
	await _shot("model")
	_choose(_dock._effort_select, "Default effort")
	_choose(_dock._model_select, "Default model")
	await _say("THIRD")
	var bar := _bar()
	_dock._hyperdot.last_run = {"ok": true, "time": "2026-01-01T00:00:00", "scope": {"full": true}}
	var headlines := []
	for state: Array in [[[], true], [[], false], [range(10), false]]:
		_dock._hyperdot.changed_files = state[0]
		_dock._hyperdot.is_current = state[1]
		headlines.append(bar._say())
	_check("the test bar is green only when nothing changed for certain", headlines[0][1] == "success_color" and headlines[1][0].ends_with("not known") and headlines[2][0].ends_with("10 or more files changed since"), headlines)
	_dock._show_tokens({"categories": [{"kind": "free", "tokens": 12000}], "totalTokens": 188000, "maxTokens": 200000}, {"rate_limits": {"five_hour": {"utilization": 38}, "seven_day": {"utilization": null}}})
	_check("a plan's limit is shown", _dock._tokens_label.text == "12k tokens left · plan 62% left", _dock._tokens_label.text)
	await _shot("low")
	_dock._new_chat()
	await _say("FOURTH")
	_check("a new chat is new", not _transcript().contains("THIRD") and str(_users()).contains("FOURTH") and not str(_users()).contains("THIRD"), _users())


## The dock was closed until now (see _run), and Claude Code is a stand-in that writes a line each time it starts.
func _test_hidden() -> void:
	await _until(func() -> bool: return _starts() > 0)
	await get_tree().create_timer(1.0).timeout
	_check("an opened dock starts Claude Code once", _starts() == 1, _starts())
	var tab: Node = _dock
	while not tab.get_parent() is TabContainer:
		tab = tab.get_parent()
	var tabs := tab.get_parent() as TabContainer
	for index in [0 if tabs.current_tab > 0 else 1, tabs.get_tab_idx_from_control(tab)]:
		tabs.current_tab = index
		await get_tree().create_timer(0.5).timeout
	_check("and not again when it is closed and opened", _dock.is_visible_in_tree() and _starts() == 1, _starts())


## A message sent at once, before the dock has started anything itself.
func _test_early() -> void:
	_check("nothing runs yet", not _dock._was_shown and not _dock._claude.is_running())
	_dock._prompt_box.text = "EARLY"
	_dock._send()
	_check("Hyperdot is connected before Claude Code starts", _dock._was_shown and _dock._claude.is_running())
	await _until(func() -> bool: return _starts() > 0)
	await get_tree().create_timer(1.0).timeout
	_check("a message before the dock settled starts Claude Code once", _starts() == 1, _starts())
	_check("and no error is shown", _transcript().contains("EARLY") and not _transcript().contains("Could not start"), _transcript())


func _starts() -> int:
	return FileAccess.get_file_as_string(_out.path_join("starts.txt")).count("\n")


## On a computer without Claude Code, PowerShell or Hyperdot: each says what is missing, and nothing breaks.
func _test_bare() -> void:
	await _until(func() -> bool: return _dock._was_shown)
	_check("says Claude Code is missing", _transcript().contains("Claude Code was not found"), _transcript())
	_check("says Hyperdot is missing", _dock._hyperdot.problem.begins_with("Hyperdot was not found"), _dock._hyperdot.problem)
	_dock._prompt_box.text = "hello"
	_dock._send()
	_check("the message is kept", _dock._prompt_box.text == "hello" and not _dock._is_busy)
	await _shot("bare")


func _test_attach() -> void:
	var notes := OS.get_environment("DOCK_TEST_NOTES")
	var files := {"type": "files", "files": ["res://picture.png", notes]}
	_check("files can be dropped", _dock._can_drop(Vector2.ZERO, files))
	_dock._drop(Vector2.ZERO, files)
	_dock._attachments.add_picture(Image.create(3000, 1000, false, Image.FORMAT_RGB8))
	await _shot("attached")
	_dock._prompt_box.text = "/hyperdot:look ATTACHED"
	await _send()
	_check("the picture and the pasted one were seen", _transcript().contains("I see 2 attached image(s)"), _transcript().right(200))
	_check("the skill was read", _all_requests().any(func(one: Dictionary) -> bool: return str(one.text).contains("ATTACHED") and str(one.text).contains(notes)), _users())
	_check("the row is empty again", _dock._attachments.items.is_empty() and not _dock._attachments.visible)
	await _say(_do("Read", {"file_path": notes}))
	_check("an attached file is read without asking", not _dock._requests.is_waiting() and not _transcript().contains("allowed"), _transcript().right(200))


func _test_picture() -> void:
	var before := _pictures()
	await _say(_do("Read", {"file_path": _path("picture.png")}))
	_check("a picture Claude reads is shown", _pictures() == before + 1, _transcript().right(300))
	await _shot("picture")
	var targets: Array = _dock._transcript._targets
	var target := targets.find(targets.filter(func(one: Dictionary) -> bool: return one.has("picture"))[0])
	_dock._transcript.meta_clicked.emit(str(target))
	await _shot("large")
	_check("a click opens it large", _dock._picture_window.visible)
	_dock._picture_window.hide()


func _test_screenshot() -> void:
	await _until(func() -> bool: return _dock._hyperdot.script_path != "")
	await _say(_do("Bash", {"command": "pwsh -NoProfile -File '%s' shot -Json" % _dock._hyperdot.script_path, "timeout": 100000}))
	await _shot("permission")
	_button("Allow").pressed.emit()
	await _until(_is_done)
	await _say(_do("Read", {"file_path": OS.get_environment("DOCK_TEST_SHOT")}))
	_check("a screenshot of the game is shown", _pictures() == 1, _transcript().right(600))
	await _shot("screenshot")


func _test_permission() -> void:
	var made := _out.path_join("made.txt")
	# Between single quotes the shell takes all but a single quote as it is.
	var ask := _do("Bash", {"command": "echo hi > '%s'" % made.replace("'", "'\\''")})
	await _say(ask)
	_check("asks first", _dock._requests.is_waiting() and not FileAccess.file_exists(made))
	var instead: LineEdit = _dock._requests.find_children("*", "LineEdit", true, false)[0]
	instead.text = "use another folder"
	instead.text_submitted.emit(instead.text)
	await _until(_is_done)
	_check("deny is obeyed, and Claude told why", not FileAccess.file_exists(made) and str(_users()).contains("use another folder"), _users())
	await _say(ask)
	_button("Allow").pressed.emit()
	await _until(_is_done)
	_check("allow is obeyed", FileAccess.file_exists(made))
	await _say(_do("Edit", {"file_path": _path("project.godot"), "old_string": "config_version=5", "new_string": "config_version=5\n; new"}))
	if _dock._requests.is_waiting():
		_button("Deny").pressed.emit()
	await _until(_is_done)
	await _say(_do("Write", {"file_path": _path("one.txt"), "content": "a\nb"}))
	await _shot("always")
	var always := _button("Allow all edits in this chat")
	if always:
		always.pressed.emit()
	await _until(_is_done)
	await _say(_do("Write", {"file_path": _path("two.txt"), "content": "c"}))
	_check("always allow asks no more", FileAccess.file_exists("res://two.txt") and not _dock._requests.is_waiting(), _transcript().right(300))
	_check("the mode menu follows", _dock._mode_select.text == "Allow all edits", _dock._mode_select.text)
	await _say(_do("Edit", {"file_path": _path("one.txt"), "old_string": "b", "new_string": "B"}))
	_check("an edit shows its lines", _transcript().contains("- b\n+ B"), _transcript().right(300))
	await _say(_do("Bash", {"command": "seq 1 9"}))
	_check("a command shows the end of its output", _transcript().contains("… 3 lines before\n4\n5"), _transcript().right(300))
	await _shot("edits")


func _test_question() -> void:
	await _say(_do("AskUserQuestion", {"questions": [
		{"question": "Which look?", "header": "Look", "multiSelect": false, "options": [{"label": "Pixel art", "description": "Low resolution, few colours", "preview": "##..##\n.####."}, {"label": "Painted", "description": "Soft brushes", "preview": "~~~~~~"}]},
		{"question": "Which platforms?", "header": "Platforms", "multiSelect": true, "options": [{"label": "PC", "description": "Windows and Linux"}, {"label": "Web", "description": "In the browser"}]}]}))
	var boxes := _dock._requests.find_children("*", "CheckBox", true, false)
	_button("Answer").pressed.emit()
	_check("an open question is not sent", _dock._requests.is_waiting())
	boxes[0].grab_focus()
	for index in [1, 2, 3]:
		boxes[index].button_pressed = true
	await _shot("question")
	_button("Answer").pressed.emit()
	await _until(_is_done)
	_check("the choices were answered", str(_users()).contains("Painted") and str(_users()).contains("PC, Web"), _users())
	await _say(_do("AskUserQuestion", {"questions": [{"question": "How big?", "header": "Size", "multiSelect": false, "options": [{"label": "Small", "description": ""}, {"label": "Large", "description": ""}]}]}))
	_dock._requests.find_children("*", "LineEdit", true, false)[0].text = "in between"
	_button("Answer").pressed.emit()
	await _until(_is_done)
	_check("an own answer is taken", str(_users()).contains("in between"), _users())


func _test_plan() -> void:
	await _say(_do("EnterPlanMode", {}))
	_check("the mode menu shows planning", _dock._mode_select.text == "Plan first", _dock._mode_select.text)
	await _say(_do("ExitPlanMode", {"plan": "x"}))
	var file := RegEx.create_from_string("/\\S+/plans/\\S+\\.md").search(_transcript())
	await _say(_do("Write", {"file_path": file.get_string(), "content": "## Steps\n\n1. Draw the coin\n2. Test it"}))
	await _say(_do("ExitPlanMode", {}))
	_check("the plan is shown for approval", _transcript().contains("Draw the coin") and _button("Yes, and allow all edits") != null, _transcript().right(300))
	await _shot("plan")
	_button("Yes, and allow all edits").pressed.emit()
	await _until(_is_done)
	_check("approving ends planning", _dock._mode_select.text == "Allow all edits", _dock._mode_select.text)


func _test_form() -> void:
	await _until(func() -> bool: return _dock._suggestions.commands.size() > 0)
	await get_tree().create_timer(2.0).timeout
	await _say(_do("mcp__forms__order", {}))
	_button("Allow").pressed.emit()
	await _until(func() -> bool: return _button("Send") != null and _dock._requests.is_waiting() and _button("Allow") == null)
	_button("Send").pressed.emit()
	_check("a missing field is not sent", _dock._requests.is_waiting())
	var edits := _dock._requests.find_children("*", "LineEdit", true, false)
	edits[0].text = "Ann"
	edits[-1].text = "2"
	_dock._requests.find_children("*", "OptionButton", true, false)[0].select(2)
	await _shot("form")
	_button("Send").pressed.emit()
	await _until(_is_done)
	var got: String = str(_users()).replace("\\", "")
	_check("the form arrives", got.contains('"name": "Ann"') and got.contains('"size": "M"') and got.contains('"count": 2') and got.contains('"gift": false'), got)
	_dock._claude.ask({"subtype": "mcp_status"}, _dock._fill_servers)
	await _until(func() -> bool: return _dock._servers_menu.item_count > 0)
	_check("the server is listed", _dock._servers_menu.get_item_text(0).begins_with("forms: connected"), _dock._servers_menu.get_item_text(0))
	_dock._servers_menu.index_pressed.emit(0)
	await get_tree().create_timer(1.0).timeout
	_dock._claude.ask({"subtype": "mcp_status"}, _dock._fill_servers)
	await get_tree().create_timer(1.0).timeout
	_check("it can be turned off", _dock._servers_menu.get_item_text(0) == "forms: disabled", _dock._servers_menu.get_item_text(0))


func _test_markdown() -> void:
	await _say("SAY " + JSON.stringify(REPLY))
	var text := _transcript()
	for one in ["Plan\n", "I changed two things in project.godot:3, see the icon and https://godotengine.org.", "• first item", "• nested [x]", "1. one", "Player", "var a := b[0] ** 2", "quoted", "Done, 2 * 3 * 4."]:
		_check("shows " + one.strip_edges(), text.contains(one), text)
	text = text.substr(text.find("Claude\nPlan"))
	_check("no marks are left", not (text.contains("**two") or text.contains("|") or text.contains("```") or text.contains("[lb]")), text)
	var targets: Array = _dock._transcript._targets
	_check("the file, the icon and the page are links", targets.has({"path": "res://project.godot", "line": 3}) and targets.has({"page": "https://godotengine.org"}), targets)
	await _shot("markdown")
	var pages: Array = _dock._transcript._targets.filter(func(target: Dictionary) -> bool: return target.has("page"))
	_dock._transcript.meta_hover_started.emit(str(_dock._transcript._targets.find(pages[0])))
	_check("a link tells where it leads", _dock._transcript.tooltip_text == pages[0].page, _dock._transcript.tooltip_text)
	_dock._transcript.meta_hover_ended.emit("")


func _test_complete() -> void:
	await _until(func() -> bool: return _dock._suggestions.commands.size() > 0)
	_type("/comp")
	_check("/ lists commands", _dock._suggestions.visible and _dock._suggestions.get_item_text(0).begins_with("/compact"), _dock._suggestions.item_count)
	_type("/look")
	_check("a skill is found by its own name", _dock._suggestions.get_item_metadata(0) == "/hyperdot:look", _dock._suggestions.get_item_metadata(0))
	_type("/hyp")
	await _shot("slash")
	_key(KEY_DOWN)
	var second: String = _dock._suggestions.get_item_metadata(1)
	_key(KEY_TAB)
	_check("Down and Tab take the second", _dock._prompt_box.text == second + " " and not _dock._suggestions.visible, _dock._prompt_box.text)
	_type("look at @pictu")
	await _until(func() -> bool: return _dock._suggestions.visible)
	_check("@ lists files", _dock._suggestions.get_item_metadata(0) == "@picture.png", _dock._suggestions.get_item_metadata(0))
	_key(KEY_ENTER)
	_check("Enter takes it and sends nothing", _dock._prompt_box.text == "look at @picture.png " and not _dock._is_busy, _dock._prompt_box.text)
	_type("SENT")
	_key(KEY_ENTER)
	_check("Enter sends", _dock._is_busy and _dock._prompt_box.text == "")
	await _until(_is_done)
	_key(KEY_UP)
	_check("Up brings it back", _dock._prompt_box.text == "SENT", _dock._prompt_box.text)
	_key(KEY_DOWN)
	_check("Down clears it", _dock._prompt_box.text == "", _dock._prompt_box.text)


func _test_queue() -> void:
	_dock._prompt_box.text = _do("Bash", {"command": "sleep 4"})
	_dock._send()
	await _until(func() -> bool: return _transcript().contains("sleep 4\n") and _transcript().contains("→"))
	_dock._prompt_box.text = "MEANWHILE"
	_dock._send()
	await _until(_is_done)
	_check("what was sent meanwhile reached Claude", _all_requests().any(func(one: Dictionary) -> bool: return one.kinds.has("tool_result") and str(one.text).contains("MEANWHILE")), _users())
	_check("in the same reply", _transcript().get_slice("DO Bash", 1).count("done ·") == 1, _transcript())
	await get_tree().create_timer(2.0).timeout
	_check("and it is ready again", not _dock._is_busy)


func _test_chats() -> void:
	await _say("APPLE [b]x")
	await _say(_do("Read", {"file_path": _path("picture.png")}))
	await _say("/hyperdot:look BANANA")
	var first: String = _dock._claude.session_id
	_dock._new_chat()
	await _say("CHERRY")
	_dock._chats_menu.about_to_popup.emit()
	var popup := _dock._chats_menu.get_popup()
	_check("both chats are listed", popup.item_count == 2 and popup.get_item_text(1).ends_with("APPLE [b]x"), popup.get_item_text(popup.item_count - 1))
	_dock._chats_menu.show_popup()
	await _shot("chats")
	popup.hide()
	popup.index_pressed.emit(1)
	var text := _transcript()
	_check("the old chat is shown", text.contains("APPLE [b]x") and text.contains("/hyperdot:look BANANA") and not text.contains("CHERRY") and not text.contains("godot_editor_context") and _pictures() == 1, text)
	await _say("DATE")
	_check("and goes on", _dock._claude.session_id == first and str(_users()).contains("APPLE") and str(_users()).contains("DATE"), _users())
	await _shot("resumed")


func _test_undo() -> void:
	_choose(_dock._mode_select, "Allow all edits")
	await _say("KEEP")
	await _say(_do("Write", {"file_path": _path("new.txt"), "content": "hi"}))
	await _say("LATER")
	var id: String = _dock._messages.keys()[1]
	_dock._on_undo_clicked(id)
	await _shot("undo")
	_check("the choices are offered", _dock._undo_menu.visible)
	_dock._undo_menu.hide()
	_dock._undo_menu.index_pressed.emit(0)
	await _until(func() -> bool: return _dock._undo_confirm.visible, 10)
	_check("the files are named first", _dock._undo_confirm.dialog_text.contains("new.txt") and FileAccess.file_exists("res://new.txt"), _dock._undo_confirm.dialog_text)
	await _shot("undo_confirm")
	_dock._undo_confirm.hide()
	_dock._undo_confirm.confirmed.emit()
	await _until(func() -> bool: return _transcript().contains("are undone"), 10)
	_check("the file is gone", not FileAccess.file_exists("res://new.txt"))
	_dock._undo_menu.index_pressed.emit(1)
	await _until(func() -> bool: return not _transcript().contains("LATER"), 10)
	_check("the chat is back before it", _transcript().contains("KEEP") and not _transcript().contains("new.txt") and _dock._prompt_box.text.contains("new.txt"), _transcript())
	await _say("AFTER")
	var users := str(_users())
	_check("Claude forgot it too", users.contains("KEEP") and users.contains("AFTER") and not users.contains("LATER") and not users.contains("new.txt"), users)
	_dock._undo_id = _dock._messages.keys()[0]
	_dock._undo_menu.index_pressed.emit(2)
	await _say("FRESH")
	_check("going back to the first starts over", not str(_users()).contains("KEEP") and not _transcript().contains("AFTER"), _users())


func _test_work() -> void:
	_choose(_dock._mode_select, "Allow all edits")
	await _say(_do("Bash", {"command": "sleep 44%d" % OS.get_process_id(), "run_in_background": true, "description": "Long wait"}))
	if _dock._requests.is_waiting():
		_button("Allow").pressed.emit()
	await _until(func() -> bool: return _dock._work.visible, 15)
	_dock._work.follow_tool("TaskCreate", {"subject": "Draw the coin"})
	_dock._work.follow_tool("TaskCreate", {"subject": "Test it"})
	_dock._work.follow_tool("TaskUpdate", {"taskId": "1", "status": "completed"})
	_dock._work.follow_tool("TaskUpdate", {"taskId": "2", "status": "in_progress"})
	await _shot("work")
	await _until(_is_done)
	var stops := _dock._work.find_children("*", "Button", true, false)
	_check("the background command is listed", stops.size() == 1, stops.size())
	stops[0].pressed.emit()
	await _until(func() -> bool: return _dock._work._background.is_empty(), 10)
	await get_tree().create_timer(1.0).timeout
	_check("Stop ends it", _left("^sleep 44%d" % OS.get_process_id()) == "", _left("^sleep 44%d" % OS.get_process_id()))
	await _until(_is_done)
	await _say(_do("Agent", {"description": "Look around", "prompt": "say hi", "subagent_type": "Explore"}))
	await get_tree().create_timer(3.0).timeout
	_check("a subagent runs and Claude is ready after it", _is_done() and _dock._work._background.is_empty() and _transcript().contains("start a subagent: Look around"), _transcript().right(400))
	_choose(_dock._mode_select, "Ask before changes")
	await _say(_do("Agent", {"description": "Write", "prompt": _do("Write", {"file_path": _path("sub.txt"), "content": "x"}), "subagent_type": "general-purpose"}))
	await _until(_is_done)
	await _until(_dock._requests.is_waiting, 10)
	await get_tree().create_timer(1.5).timeout
	_check("a subagent's question stays when Claude is done", _is_done() and _dock._requests.is_waiting() and _dock._status.text == "Waiting for you", _dock._status.text)
	_button("Allow").pressed.emit()
	await _until(func() -> bool: return FileAccess.file_exists("res://sub.txt"), 10)
	_check("and is obeyed", FileAccess.file_exists("res://sub.txt"))


func _test_clear() -> void:
	await _say("BEFORE")
	await _say("/compact")
	_check("summing up is told", _transcript().contains("summed up"), _transcript().right(300))
	await _say("/clear")
	await get_tree().create_timer(1.0).timeout
	_check("/clear empties the chat", not _transcript().contains("BEFORE"), _transcript())
	await _say("AGAIN")
	_check("and it goes on", _transcript().contains("I see 0 attached") and not str(_users()).contains("BEFORE"), _users())
	await _say("/context")
	_check("Claude Code's own commands answer", _transcript().right(3000).to_lower().contains("tokens"), _transcript().right(300))
	await _shot("context")


## Hyperdot is updated from its source; the dock and Claude know what is new, and the newer dock can be put in.
func _test_update() -> void:
	await _until(func() -> bool: return not _dock._skills_menu.disabled)
	await _until(func() -> bool: return not _dock._suggestions.commands.is_empty())
	await _say("BEFORE")
	var skills: int = _dock._skills_menu.get_popup().item_count
	await _shot("update-button")
	_dock._update_hyperdot()
	_check("the button waits meanwhile", _bar()._update_button.disabled and _bar()._headline.text == "Updating Hyperdot…", _bar()._headline.text)
	await _until(func() -> bool: return _transcript().contains("Hyperdot was"), 40.0)
	_check("what is new is told", _transcript().contains("New: skill brand-new. This dock has a new version too, 9."), _transcript().right(300))
	_check("the menu has it", _dock._skills_menu.get_popup().item_count == skills + 1)
	await _until(func() -> bool: return str(_dock._suggestions.commands).contains("hyperdot:brand-new"))
	_check("Claude has it, in the same chat", str(_dock._suggestions.commands).contains("hyperdot:brand-new") and _dock._has_chat)
	await _say("/hyperdot:brand-new")
	_check("and uses it", str(_all_requests()).contains("Say hello."), _transcript().right(200))
	await _shot("update")
	_dock._update_hyperdot()
	await _until(func() -> bool: return _transcript().contains("Hyperdot is up to date"), 40.0)
	_check("a second time there is nothing new", true)
	OS.execute("git", ["-C", _dock._hyperdot.kit_folder(), "remote", "set-url", "origin", "/none"])
	_dock._update_hyperdot()
	await _until(func() -> bool: return _transcript().contains("Hyperdot was not updated"), 40.0)
	_check("a failure is told", _transcript().contains("'/none' does not appear to be a git repository"), _transcript().right(200))
	_dock._hyperdot.updater.start(ProjectSettings.globalize_path("res://").trim_suffix("/"), "")
	_check("the game's own repository is left alone", _transcript().contains("is part of another repository") and not _dock._hyperdot.updater.is_running)
	_check("the button offers the new dock", _bar()._update_button.text == "Restart", _bar()._update_button.text)
	var reason: String = _dock.Updater.replace_dock(_dock._hyperdot.kit_folder())
	_check("the new dock is put in", reason == "" and _dock.Updater.newer_dock(_dock._hyperdot.kit_folder()) == "" and FileAccess.file_exists("res://addons/hyperdot_dock/new_file.txt"), reason)
	_check("the old one is kept", Array(DirAccess.get_directories_at("res://.godot")).any(func(folder: String) -> bool: return folder.begins_with("hyperdot_dock_") and FileAccess.file_exists("res://.godot/%s/chat_dock.gd" % folder)))


func _bar() -> Node:
	return _dock.find_children("*", "VBoxContainer", true, false).filter(func(one: Node) -> bool: return one.get_script() == _dock.TestBar)[0]


## Files Claude changes while they are open, with and without the user's own changes, and while the game runs.
func _test_sync() -> void:
	_choose(_dock._mode_select, "Allow all edits")
	EditorInterface.edit_script(load("res://main.gd"))
	await get_tree().create_timer(0.5).timeout
	EditorInterface.play_main_scene()
	await _until(EditorInterface.is_playing_scene)
	EditorInterface.get_edited_scene_root().set_meta("mark", true)
	EditorInterface.mark_scene_as_unsaved()
	await get_tree().create_timer(0.3).timeout
	await _say(_do("Read", {"file_path": _path("main.gd")}))
	_check("the scene in front is saved while the game runs", FileAccess.get_file_as_string("res://main.tscn").contains("metadata/mark"), FileAccess.get_file_as_string("res://main.tscn"))
	_check("Claude hears that the game runs", str(_all_requests()).contains("running the game"))
	await _say(_do("Edit", {"file_path": _path("main.gd"), "old_string": "extends", "new_string": "# CHANGED\nextends"}))
	await get_tree().create_timer(1.0).timeout
	_check("the open script is the new one", _code().text.contains("# CHANGED"), _code().text.left(80))
	_check("the game still runs", EditorInterface.is_playing_scene())
	var scene := FileAccess.get_file_as_string("res://main.tscn")
	var line := RegEx.create_from_string("\\[node name=\"(\\w+)\"[^\\]]*\\]").search(scene)
	await _say(_do("Read", {"file_path": _path("main.tscn")}))
	await _say(_do("Edit", {"file_path": _path("main.tscn"), "old_string": line.get_string(), "new_string": line.get_string().replace(line.get_string(1), "Renamed")}))
	await get_tree().create_timer(1.0).timeout
	_check("the game runs on after a scene changed too", EditorInterface.is_playing_scene())
	EditorInterface.stop_playing_scene()
	_check("the open scene is the new one", EditorInterface.get_edited_scene_root().name == "Renamed", EditorInterface.get_edited_scene_root().name)
	_check("without a question", not _asks_about_files())
	_dock._save_setting(ChatDock.SETTING_SAVE, false)
	EditorInterface.get_edited_scene_root().name = "Mine"
	EditorInterface.mark_scene_as_unsaved()
	await _say(_do("Edit", {"file_path": _path("main.tscn"), "old_string": "Renamed", "new_string": "Again"}))
	await get_tree().create_timer(1.0).timeout
	_check("the user's unsaved scene is kept", EditorInterface.get_edited_scene_root().name == "Mine", EditorInterface.get_edited_scene_root().name)
	_check("and Godot asks", _asks_about_files())
	await _shot("sync")


func _code() -> TextEdit:
	return EditorInterface.get_script_editor().get_current_editor().get_base_editor()


func _asks_about_files() -> bool:
	for window: Window in EditorInterface.get_base_control().get_window().find_children("*", "ConfirmationDialog", true, false):
		if window.visible and window.title.contains("modified outside Godot"):
			return true
	return false


func _test_stop() -> void:
	_dock._prompt_box.text = _do("Bash", {"command": "sleep 43%d" % OS.get_process_id()})
	_dock._send()
	await _until(func() -> bool: return _transcript().contains("run: sleep"))
	await get_tree().create_timer(3.0).timeout
	var session: String = _dock._claude.session_id
	var from := Time.get_ticks_msec()
	_dock._stop()
	await _until(_is_done)
	_check("stops without being ended", Time.get_ticks_msec() - from < 4000 and _dock._claude.is_running(), Time.get_ticks_msec() - from)
	await get_tree().create_timer(1.0).timeout
	_check("its command is gone", _left("^sleep 43%d" % OS.get_process_id()) == "", _left("^sleep 43%d" % OS.get_process_id()))
	await _say("still there?")
	_check("the chat goes on", _dock._claude.session_id == session and _transcript().contains("I see 0 attached"), _transcript().right(200))
	await _say(_do("Bash", {"command": "echo hi > %s" % _path("never.txt")}))
	_check("it waits for an answer", _dock._requests.is_waiting())
	_dock._stop()
	await _until(_is_done)
	await get_tree().create_timer(0.5).timeout
	_check("stopping takes the question away", not _dock._requests.is_waiting() and not _dock._requests.visible)
	_dock._claude._process_.kill()
	await _until(func() -> bool: return not _dock._claude.is_running())
	_choose(_dock._mode_select, "Plan first")
	await _say("back again")
	_check("the next message brings the chat back", str(_users()).contains("still there?") and str(_users()).contains("back again"), _users())
	_check("in the mode chosen meanwhile", _dock._mode_select.text == "Plan first" and _dock._mode == "plan", _dock._mode)


func _test_tests() -> void:
	await _until(func() -> bool: return not _dock._hyperdot._is_asking_status and not _dock._hyperdot.offers.is_empty())
	var bar: Node = _dock.find_children("*", "VBoxContainer", true, false).filter(func(one: Node) -> bool: return one.has_method("_say"))[0]
	bar._on_button_pressed()
	_check("the run starts", bar._run_button.text == "Stop", bar._headline.text)
	await get_tree().create_timer(3.0).timeout
	await _shot("testing")
	await _until(func() -> bool: return _dock._hyperdot.step == "" and not _dock._hyperdot._is_asking_status, 90)
	_log.store_line("headline: %s\ndetails: %s" % [bar._headline.text, bar._details.get_parsed_text()])
	for failure in _dock._hyperdot.failures.filter(func(one: Dictionary) -> bool: return one.line > 0):
		bar._open("%s:%d" % [failure.file, failure.line])
		await get_tree().create_timer(1.0).timeout
		var script := EditorInterface.get_script_editor().get_current_script()
		_check("a click opens the failing line", script != null and str(failure.file).ends_with(script.resource_path.get_file()), failure)
	await _shot("tests")


func _test_teststop() -> void:
	await _until(func() -> bool: return not _dock._hyperdot._is_asking_status and not _dock._hyperdot.offers.is_empty())
	_dock._hyperdot.run_tests()
	await get_tree().create_timer(3.0).timeout
	_dock._hyperdot.stop_tests()
	await _until(func() -> bool: return _dock._hyperdot.step == "")
	_check("the test run stops", _dock._hyperdot.problem == "Stopped.", _dock._hyperdot.problem)
	var left := _left("hyperdot.ps1 [t]est.*" + _path("").trim_suffix("/"))
	_check("nothing of it is left", left == "", left)


# ----------------------------------------------------------------

func _path(file: String) -> String:
	return ProjectSettings.globalize_path("res://" + file)


func _do(tool: String, input: Dictionary) -> String:
	return "DO %s %s" % [tool, JSON.stringify(input)]


func _press(menu: MenuButton, offer: String) -> void:
	var popup := menu.get_popup()
	for index in popup.item_count:
		if popup.get_item_text(index).begins_with(offer + ":"):
			popup.index_pressed.emit(index)


func _choose(select: OptionButton, text: String) -> void:
	for index in select.item_count:
		if select.get_item_text(index) == text:
			select.select(index)
			select.item_selected.emit(index)
			return
	_check("there is a choice " + text, false)


## The button with this text on what Claude waits for.
func _button(text: String) -> Button:
	for button: Button in _dock._requests.find_children("*", "Button", true, false):
		if button.text == text and not button.is_queued_for_deletion() and not button.get_parent().get_parent().is_queued_for_deletion():
			return button
	return null


func _type(text: String) -> void:
	_dock._prompt_box.grab_focus()
	_dock._prompt_box.text = ""
	_dock._prompt_box.insert_text_at_caret(text)
	_dock._suggestions._update()


func _key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	_dock._on_prompt_input(event)


func _say(text: String) -> void:
	_dock._prompt_box.text = text
	await _send()


func _send() -> void:
	_dock._send()
	await _until(func() -> bool: return _is_done() or _dock._requests.is_waiting())


func _is_done() -> bool:
	return not _dock._is_busy


func _transcript() -> String:
	return _dock._transcript.get_parsed_text()


func _pictures() -> int:
	return _dock._transcript._entries.filter(func(one: Array) -> bool: return one[0] == "_draw_picture").size()


## What the server was asked, oldest first; without requests that only want a title or a summary.
func _all_requests() -> Array:
	var requests := []
	for line in FileAccess.get_file_as_string(_out.path_join("api.log")).split("\n", false):
		var request: Dictionary = JSON.parse_string(line)
		if request.tools > 0:
			requests.append(request)
	return requests


## The end of every message from the user in the last request.
func _users() -> Array:
	return _all_requests()[-1].users


func _left(pattern: String) -> String:
	var output := []
	OS.execute("pgrep", ["-af", pattern], output)
	return str(output[0]).strip_edges()


func _check(what: String, is_ok: bool, got: Variant = "") -> void:
	_log.store_line(("ok    " if is_ok else "FAIL  ") + "%3d s  " % (Time.get_ticks_msec() / 1000) + what + ("" if is_ok else " | got: %s" % str(got).replace("\n", "⏎")))
	_log.flush()


func _until(is_true: Callable, seconds := 25.0) -> void:
	var end := Time.get_ticks_msec() + seconds * 1000
	while not is_true.call():
		if Time.get_ticks_msec() > end:
			_check("waited too long at line %d" % get_stack()[1].line if get_stack().size() > 1 else "waited too long", false, _transcript().right(200))
			return
		await get_tree().process_frame


func _shot(name: String) -> void:
	await get_tree().create_timer(0.6).timeout
	get_tree().root.get_texture().get_image().save_png(_out.path_join(name + ".png"))


# ---------------------------------------------------------------- stress

## The longest the editor stood still since it was last asked, in milliseconds.
var _longest_frame := 0
var _last_frame := 0


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if _last_frame:
		_longest_frame = maxi(_longest_frame, now - _last_frame)
	_last_frame = now


func _measure(what: String, most: int) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	_log.store_line("      %s: longest frame %d ms, %d MB" % [what, _longest_frame, OS.get_static_memory_usage() / 1048576])
	_check(what + ": the editor stands still for no more than %d ms" % most, _longest_frame <= most, _longest_frame)
	_longest_frame = 0


func _delta(text: String) -> void:
	_dock._on_said({"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"type": "text_delta", "text": text}}})


## A long chat, a long reply, one very long line, a huge command output, a huge diff and a huge picture.
func _test_flood() -> void:
	await _until(func() -> bool: return _dock._model_select.item_count > 1)
	await get_tree().create_timer(2.0).timeout
	_longest_frame = 0
	for turn in 400:
		_dock._transcript.add_user("message %d" % turn, "id%d" % turn)
		_dock._on_said({"type": "assistant", "uuid": "u%d" % turn, "message": {"id": "m%d" % turn, "content": [{"type": "text", "text": REPLY}, {"type": "tool_use", "id": "t%d" % turn, "name": "Bash", "input": {"command": "ls"}}]}})
		_dock._on_said({"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "t%d" % turn, "content": "ok"}]}, "tool_use_result": {"stdout": "a\nb\nc"}})
		if turn % 10 == 0:
			await get_tree().process_frame
	await _measure("a chat of 400 turns", 1000)
	for piece in 6000:
		_delta("word %d%s" % [piece, "\n" if piece % 12 == 0 else " "])
		if piece % 40 == 0:
			await get_tree().process_frame
	_dock._transcript.end_stream()
	await _measure("a reply of 6000 pieces", 1000)
	for piece in 3000:
		_delta("x".repeat(100))
		if piece % 100 == 0:
			await get_tree().process_frame
	_dock._transcript.end_stream()
	await _measure("a line of 300,000 letters", 2000)
	_dock._tools["big"] = {"name": "Bash", "file": ""}
	_dock._on_said({"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "big", "content": "ok"}]}, "tool_use_result": {"stdout": "a line of output\n".repeat(300000)}})
	await _measure("5 MB of output", 1000)
	_dock._tools["edit"] = {"name": "Write", "file": "x"}
	_dock._on_said({"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "edit", "content": "ok"}]}, "tool_use_result": {"content": "a line\n".repeat(200000), "structuredPatch": []}})
	await _measure("a file of 200,000 lines", 1500)
	var picture := Image.create(6000, 6000, false, Image.FORMAT_RGB8)
	picture.fill(Color.RED)
	var block := {"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": Marshalls.raw_to_base64(picture.save_png_to_buffer())}}
	_longest_frame = 0
	_last_frame = Time.get_ticks_msec()
	_dock._transcript.add_picture(block, "big")
	await _measure("a picture of 6000 by 6000", 3000)
	_dock._transcript.go_back("id200")
	await _measure("going back 200 turns", 3000)
	_check("and it is back", not _transcript().contains("message 200") and _transcript().contains("message 199"))
	await _say("STILL")
	_check("the chat still works", str(_all_requests()).contains("STILL"))


## Messages in quick succession, stopping at once, new chats in the middle of a reply.
func _test_rapid() -> void:
	await _until(func() -> bool: return _dock._model_select.item_count > 1)
	for number in 12:
		_dock._prompt_box.text = "QUICK%d" % number
		_dock._send()
		await get_tree().create_timer(0.05).timeout
	await _until(_is_done)
	await get_tree().create_timer(1.5).timeout
	await _until(_is_done)
	var asked := str(_all_requests())
	_check("every quick message arrived", range(12).all(func(number: int) -> bool: return asked.contains("QUICK%d" % number)))
	for number in 6:
		_dock._prompt_box.text = "SAY \"%s\"" % "long ".repeat(400)
		_dock._send()
		await get_tree().create_timer(0.1 * number).timeout
		_dock._stop()
		await _until(_is_done)
	await _say("AFTER-STOPS")
	_check("after six stops it answers", str(_users()).contains("AFTER-STOPS"))
	for number in 6:
		_dock._prompt_box.text = "SAY \"%s\"" % "long ".repeat(400)
		_dock._send()
		await get_tree().create_timer(0.15 * number).timeout
		_dock._new_chat()
	await _until(func() -> bool: return _dock._claude.is_running())
	await get_tree().create_timer(1.0).timeout
	_check("nothing of the old chats is shown", not _transcript().contains("long long"), _transcript().right(200))
	await _say("AFTER-NEWS")
	_check("after six new chats it answers", str(_users()).contains("AFTER-NEWS") and not str(_users()).contains("AFTER-STOPS"))
	await get_tree().create_timer(0.5).timeout
	_check("one Claude is left", _claudes() == 1, _claudes())


## Claude Code dies in the middle of its work.
func _test_killed() -> void:
	await _until(func() -> bool: return _dock._model_select.item_count > 1)
	for number in 4:
		await _say("BEFORE%d" % number)
		_dock._prompt_box.text = _do("Bash", {"command": "sleep 30"})
		_dock._send()
		await get_tree().create_timer(0.8).timeout
		for process in _mine("claude -p --input"):
			OS.kill(process)
		await _until(_is_done)
	_check("the end is told", _transcript().contains("Claude Code ended"), _transcript().right(300))
	_dock._requests.withdraw_all()
	await _say("ALIVE")
	_check("it goes on in the same chat", str(_users()).contains("ALIVE") and str(_users()).contains("BEFORE3"), _transcript().right(300))
	await get_tree().create_timer(0.5).timeout
	_check("one Claude is left", _claudes() == 1, _claudes())


## The plugin is turned off and on, also in the middle of a reply and of a test run.
func _test_toggle() -> void:
	var nodes := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	for number in 8:
		await get_tree().create_timer(0.4).timeout
		if number % 2:
			_dock._prompt_box.text = "SAY \"%s\"" % "long ".repeat(400)
			_dock._send()
			_dock._hyperdot.run_tests()
			await get_tree().create_timer(0.2 * number).timeout
		EditorInterface.set_plugin_enabled("hyperdot_dock", false)
		await get_tree().create_timer(0.3).timeout
		EditorInterface.set_plugin_enabled("hyperdot_dock", true)
		await get_tree().process_frame
		_dock = _find_dock(get_tree().root)
	var tab: Node = _dock
	while tab and not tab.get_parent() is TabContainer:
		tab = tab.get_parent()
	(tab.get_parent() as TabContainer).current_tab = (tab.get_parent() as TabContainer).get_tab_idx_from_control(tab)
	await _until(func() -> bool: return _dock._model_select.item_count > 1)
	await get_tree().create_timer(2.0).timeout
	await get_tree().create_timer(0.5).timeout
	_check("one Claude is left", _claudes() == 1, _claudes())
	_check("no test run is left", _mine("hyperdot.ps1 test").is_empty(), _mine("hyperdot.ps1 test"))
	_log.store_line("      orphan nodes %d -> %d" % [nodes, Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)])
	await _say("AFTER")
	_check("the chat works", str(_users()).contains("AFTER"))


## What no version of Claude Code or Hyperdot should send, but one may.
func _test_garbage() -> void:
	await _until(func() -> bool: return _dock._model_select.item_count > 1)
	var odd: Array = [null, 7, "text", [], {}, [null], ["x"], [{}], {"a": null}, true, 1e300]
	var paths := [["message"], ["message", "content"], ["message", "id"], ["event"], ["event", "delta"], ["event", "message"], ["request"], ["request", "input"], ["request", "input", "questions"], ["request", "tool_name"], ["request", "permission_suggestions"], ["request", "requested_schema"], ["request", "requested_schema", "properties"], ["rate_limit_info"], ["tasks"], ["commands"], ["errors"], ["result"], ["tool_use_result"], ["tool_use_result", "structuredPatch"], ["tool_use_result", "stdout"], ["permissionMode"], ["status"], ["estimated_tokens"], ["duration_ms"], ["attempt"], ["parent_tool_use_id"], ["uuid"]]
	var good: Array = [
		{"type": "assistant", "uuid": "a", "message": {"id": "m", "content": [{"type": "text", "text": "x"}, {"type": "tool_use", "id": "g", "name": "Write", "input": {"file_path": "x"}}]}},
		{"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "g", "content": [{"type": "image", "source": {}}]}]}, "tool_use_result": {"structuredPatch": [{"lines": ["+x"]}], "content": "x"}},
		{"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"type": "text_delta", "text": "x"}}},
		{"type": "control_request", "request_id": "q", "request": {"subtype": "can_use_tool", "tool_name": "AskUserQuestion", "input": {"questions": [{"question": "q", "options": [{"label": "l"}]}]}}},
		{"type": "control_request", "request_id": "p", "request": {"subtype": "can_use_tool", "tool_name": "Bash", "permission_suggestions": [{"type": "addRules", "rules": [{"toolName": "Bash"}]}], "input": {"command": "ls"}}},
		{"type": "control_request", "request_id": "e", "request": {"subtype": "elicitation", "message": "m", "requested_schema": {"type": "object", "properties": {"a": {"type": "string"}}}}},
		{"type": "rate_limit_event", "rate_limit_info": {"status": "rejected", "resetsAt": 1}},
		{"type": "result", "duration_ms": 1, "result": "x"}, {"type": "result", "is_error": true, "errors": ["x"]}]
	for subtype in ["init", "status", "thinking_tokens", "api_retry", "background_tasks_changed", "task_progress", "commands_changed", "permission_denied", "informational"]:
		good.append({"type": "system", "subtype": subtype})
	var count := 0
	for message: Dictionary in good:
		_dock._on_said(message.duplicate(true))
		for path: Array in paths:
			for value: Variant in odd:
				var broken := message.duplicate(true)
				var at: Dictionary = broken
				var fits := true
				for key: String in path.slice(0, -1):
					if not at.get(key) is Dictionary:
						fits = false
						break
					at = at[key]
				if not fits or message.type != "system" and not at.has(path[-1]):
					continue
				at[path[-1]] = value
				print("GARBAGE ", JSON.stringify(broken).left(300))
				_dock._on_said(broken)
				count += 1
		_dock._requests.withdraw_all()
		await get_tree().process_frame
	print("GARBAGE END")
	_check("%d odd messages later the dock is there" % count, is_instance_valid(_dock))
	_dock._set_busy(false)
	_dock._new_chat()
	await _until(func() -> bool: return _dock._claude.is_running())
	await _say("SANE")
	_check("and a new chat works", str(_users()).contains("SANE"), _transcript().right(200))


## What is hard to bring about in a chat.
func _test_details() -> void:
	const PipeProcess := preload("res://addons/hyperdot_dock/pipe_process.gd")
	const Places := preload("res://addons/hyperdot_dock/places.gd")
	const RequestPanel := preload("res://addons/hyperdot_dock/request_panel.gd")
	const ToolText := preload("res://addons/hyperdot_dock/tool_text.gd")
	const Updater := preload("res://addons/hyperdot_dock/updater.gd")
	var odd := "\u001b[31mred\u001b[0m \u000b \\v \\\u000b \u0001 é 😀 \" \n\t"
	var json: String = PipeProcess._to_json({"text": odd, "at": {odd: [1, true]}})
	var output := []
	# .NET's reader is as strict as Claude Code's.
	var reader := _write_text("read.ps1", "[System.Text.Json.JsonDocument]::Parse([System.IO.File]::ReadAllText($args[0])).RootElement.GetProperty('text').GetString().Length")
	OS.execute("pwsh", ["-NoProfile", "-File", reader, _write_text("text.json", json)], output, true)
	# It counts the picture sign as two.
	_check("control characters reach Claude", str(output[0]).to_int() == odd.length() + 1 and JSON.parse_string(json).text == odd, output)
	_check("a file on another computer is not asked for", Places.find("//host/share/a.png").is_empty() and Places.find("\\\\host\\share\\a.png").is_empty())
	var words: PackedStringArray = RequestPanel._describe_rules([
		{"type": "addRules", "behavior": "allow", "destination": "userSettings", "rules": [{"toolName": "Edit", "ruleContent": "/src/**"}, {"toolName": "Bash"}]},
		{"type": "removeRules", "behavior": "deny", "destination": "localSettings", "rules": [{"toolName": "Read", "ruleContent": "x"}]}])
	_check("each rule is named in full", words == PackedStringArray(["Always allow Edit(/src/**) in all your projects", "Always allow Bash in all your projects", "Remove the rule for Read(x) in this project"]), words)
	var preview := str(ToolText.preview("mcp__godot__run", {"code": "a".repeat(100) + "\nOS.execute()", "times": 3}))
	_check("all of an unknown tool's input is shown", preview.contains("OS.execute()") and preview.contains("times: 3"), preview)
	# Two requests at once: a second click on Allow must not answer the second.
	var answers := []
	var note := func(request: Dictionary, _response: Dictionary, _words: String, _is_yes: bool) -> void: answers.append(request.id)
	_dock._requests.answered.connect(note)
	for id in ["one", "two"]:
		_dock._requests.add(id, {"subtype": "can_use_tool", "tool_name": "Bash", "input": {"command": id}})
	await get_tree().create_timer(0.7).timeout
	_click("Allow")
	await get_tree().process_frame
	_click("Allow")
	_check("a double click answers one request", answers == ["one"], answers)
	await get_tree().create_timer(0.7).timeout
	_click("Allow")
	_check("the next one can be answered then", answers == ["one", "two"], answers)
	# The same with real clicks, both in one frame, as in an editor that is slow for a moment.
	answers.clear()
	for id in ["three", "four"]:
		_dock._requests.add(id, {"subtype": "can_use_tool", "tool_name": "Bash", "input": {"command": id}})
	await get_tree().create_timer(0.9).timeout
	var at := _button("Allow").get_global_rect().get_center()
	# A button of an older Godot takes a click only once the mouse has come to it.
	Input.warp_mouse(at)
	await get_tree().create_timer(0.3).timeout
	for number in 2:
		for pressed in [true, false]:
			var event := InputEventMouseButton.new()
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = pressed
			event.position = at
			event.global_position = at
			Input.parse_input_event(event)
	Input.flush_buffered_events()
	_check("two clicks in one frame answer one request", answers == ["three"], answers)
	_dock._requests.answered.disconnect(note)
	_dock._requests.withdraw_all()
	await get_tree().process_frame
	# What hides from the eye is shown.
	var hidden := ToolText.colored(ToolText.preview("Bash", {"command": "echo \u202Etxt\u202C \u200B[b]\r\nend", "dangerouslyDisableSandbox": true}), 9, Color.RED, Color.RED)
	_check("invisible characters and a command's options are shown", hidden.contains("echo <U+202E>txt<U+202C> <U+200B>[lb]b][/code]") and hidden.contains("dangerouslyDisableSandbox: true") and not hidden.contains("\u202E"), hidden)
	_check("a server's tool keeps its whole name", ToolText.short_name("mcp__srv__delete__read") == "srv: delete__read" and ToolText.short_name("mcp__srv") == "every tool of srv", ToolText.short_name("mcp__srv__delete__read"))
	# A long command with several rules: all buttons and rules stay in the window.
	var rules := [{"type": "addRules", "behavior": "allow", "destination": "userSettings", "rules": [{"toolName": "Bash", "ruleContent": "npm run build --workspace=a-long-name:*"}]}, {"type": "setMode", "mode": "acceptEdits", "destination": "session"}]
	var many := [{"type": "addRules", "behavior": "allow", "destination": "userSettings", "rules": range(10).map(func(number: int) -> Dictionary: return {"toolName": "Bash", "ruleContent": "make %d" % number})}]
	_dock._requests.add("many", {"subtype": "can_use_tool", "tool_name": "Bash", "input": {"command": "echo a line\n".repeat(120)}, "permission_suggestions": many})
	await _shot("many")
	_check("many rules leave the rest in the window", _dock._send_button.get_global_rect().end.y <= get_tree().root.size.y, _dock._send_button.get_global_rect())
	_dock._requests.withdraw_all()
	_dock._requests.add("plan", {"subtype": "can_use_tool", "tool_name": "ExitPlanMode", "input": {"plan": "x", "allowedPrompts": range(12).map(func(number: int) -> Dictionary: return {"tool": "Bash", "prompt": "run the tests, number %d" % number})}})
	await _shot("prompts")
	_check("so do many of a plan's wishes", _button("Yes").get_global_rect().end.y < _dock._send_button.get_global_rect().end.y and _dock._send_button.get_global_rect().end.y <= get_tree().root.size.y, _dock._send_button.get_global_rect())
	_dock._requests.withdraw_all()
	for suggestions: Array in [rules, rules.slice(0, 1)]:
		_dock._requests.add("long", {"subtype": "can_use_tool", "tool_name": "Bash", "input": {"command": "echo a line of a long command\n".repeat(120)}, "permission_suggestions": suggestions})
		await _shot("long%d" % suggestions.size())
		var bottom: float = minf(get_tree().root.size.y, _dock.get_parent_control().get_global_rect().end.y) + 1.0
		var parts: Array = _dock._requests._box.get_children() + [_dock._prompt_box, _dock._send_button]
		_check("a long command leaves the rest in the window", parts.all(func(part: Control) -> bool: return part.get_global_rect().end.y <= bottom), [bottom, parts.map(func(part: Control) -> float: return part.get_global_rect().end.y)])
		var told: Array = _dock._requests._box.find_children("*", "Label", true, false) + _dock._requests._box.find_children("*", "Button", true, false)
		_check("what is always allowed is told in full", told.any(func(part: Control) -> bool: return part.text.contains("Bash(npm run build --workspace=a-long-name:*) in all your projects") and part.get("text_overrun_behavior") == TextServer.OVERRUN_NO_TRIMMING), told)
		_dock._requests.withdraw_all()
		await get_tree().process_frame
	# Forms: nothing is dropped or made up.
	var sent := []
	var keep := func(_request: Dictionary, response: Dictionary, _words: String, _is_yes: bool) -> void: sent.append(response)
	_dock._requests.answered.connect(keep)
	_dock._requests.add("form", {"subtype": "elicitation", "message": "m", "requested_schema": {"type": "object", "required": ["tags"], "properties": {
		"count": {"type": "integer"}, "size": {"type": "string", "enum": ["S", "M"]}, "tags": {"type": "array", "items": {"enum": ["a", "b"]}}}}})
	await get_tree().create_timer(0.7).timeout
	var edit: LineEdit = _dock._requests.find_children("*", "LineEdit", true, false)[0]
	edit.text = "1.5"
	_click("Send")
	_check("a number that is not whole is not sent", sent.is_empty(), sent)
	edit.text = "2"
	_dock._requests.find_children("*", "CheckBox", true, false)[1].button_pressed = true
	_click("Send")
	_check("a form sends what was filled in, and no more", sent.size() == 1 and sent[0].get("content") == {"count": 2, "tags": ["b"]}, sent)
	_dock._requests.answered.disconnect(keep)
	# A program that ends and leaves one behind that holds its pipes.
	var process := PipeProcess.new()
	var ends := [0]
	var said := []
	process.exited.connect(func() -> void: ends[0] += 1)
	process.line_received.connect(func(line: String, _is_error: bool) -> void: said.append(line))
	process.start("/bin/sh", PackedStringArray(["-c", "setsid sleep 9 2>&2 >/dev/null & echo hello"]))
	var from := Time.get_ticks_msec()
	while ends[0] == 0 and Time.get_ticks_msec() < from + 8000:
		process.poll()
		await get_tree().process_frame
	_check("a program left behind does not hold it up", ends[0] == 1 and said == ["hello"] and Time.get_ticks_msec() < from + 5000, [ends, said, Time.get_ticks_msec() - from])
	_check("and it starts again", process.start("/bin/sh", PackedStringArray(["-c", "exit"])) == OK)
	process.shutdown()
	# A game inside a repository that holds Hyperdot too.
	OS.execute("git", ["init", "-q", _out])
	var updater := Updater.new()
	var problems := []
	updater.finished.connect(func(problem: String, _before: String, _after: String) -> void: problems.append(problem))
	updater.start(_out, "")
	_check("a repository around the game is left alone", problems.size() == 1 and problems[0].contains("part of another repository"), problems)


func _write_text(name: String, text: String) -> String:
	var file := FileAccess.open(_out.path_join(name), FileAccess.WRITE)
	file.store_string(text)
	file.close()
	return _out.path_join(name)


func _click(text: String) -> void:
	for button: Button in _dock._requests.find_children("*", "Button", true, false):
		if button.text == text and not button.disabled and not button.is_queued_for_deletion() and button.is_visible_in_tree():
			button.pressed.emit()
			return


## Many messages in one chat, and what the editor holds after them.
func _test_soak() -> void:
	await _until(func() -> bool: return _dock._model_select.item_count > 1)
	_choose(_dock._mode_select, "Allow all edits")
	var before := []
	for number in 40:
		if number == 16:
			before = [Performance.get_monitor(Performance.OBJECT_NODE_COUNT), Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT), Performance.get_monitor(Performance.OBJECT_COUNT), Performance.get_monitor(Performance.MEMORY_STATIC) / 1e6]
		match number % 4:
			0: await _say("TURN%d" % number)
			1: await _say(_do("Read", {"file_path": _path("project.godot")}))
			2: await _say(_do("Write", {"file_path": _path("soak.txt"), "content": str(number)}))
			3: await _say("SAY \"%s\"" % "**word** `code` ".repeat(60))
	var after := [Performance.get_monitor(Performance.OBJECT_NODE_COUNT), Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT), Performance.get_monitor(Performance.OBJECT_COUNT), Performance.get_monitor(Performance.MEMORY_STATIC) / 1e6]
	_log.store_line("      nodes, orphans, objects, MB: %s -> %s" % [before, after])
	_check("24 more messages leave nothing behind", after[0] - before[0] < 20 and after[1] - before[1] < 5 and after[2] - before[2] < 2000 and after[3] - before[3] < 30, [before, after])
	_check("one Claude is left", _claudes() == 1, _claudes())


## The user's unsaved scene and Claude's change to the same scene: neither is lost without a question.
func _test_conflict() -> void:
	_choose(_dock._mode_select, "Allow all edits")
	await _say(_do("Read", {"file_path": _path("main.tscn")}))
	EditorInterface.get_edited_scene_root().set_meta("mine", true)
	EditorInterface.mark_scene_as_unsaved()
	_dock._save_setting(ChatDock.SETTING_SAVE, false)
	await _say(_do("Edit", {"file_path": _path("main.tscn"), "old_string": "name=\"Main\"", "new_string": "name=\"FromClaude\""}))
	_check("Claude's change is on disk", FileAccess.get_file_as_string("res://main.tscn").contains("FromClaude"), _transcript().right(300))
	_dock._save_setting(ChatDock.SETTING_SAVE, true)
	await _say("NEXT")
	_check("the next message does not save over it", FileAccess.get_file_as_string("res://main.tscn").contains("FromClaude"))
	_check("the user's version is still open", EditorInterface.get_edited_scene_root().has_meta("mine"))
	_check("Godot asks", _asks_about_files())
	# The same with a script, once the scene is settled.
	EditorInterface.reload_scene_from_path("res://main.tscn")
	_dock.Scenes.remember("res://main.tscn")
	for window: Window in EditorInterface.get_base_control().get_window().find_children("*", "ConfirmationDialog", true, false):
		window.hide()
	EditorInterface.edit_script(load("res://main.gd"))
	await get_tree().create_timer(0.5).timeout
	await _say(_do("Read", {"file_path": _path("main.gd")}))
	_code().insert_text_at_caret("# MINE\n")
	_dock._save_setting(ChatDock.SETTING_SAVE, false)
	await _say(_do("Edit", {"file_path": _path("main.gd"), "old_string": "extends", "new_string": "# CLAUDE\nextends"}))
	_dock._save_setting(ChatDock.SETTING_SAVE, true)
	await _say("AND")
	_check("a script changed by both is not saved over either", FileAccess.get_file_as_string("res://main.gd").contains("# CLAUDE") and _transcript().contains("res://main.gd was not saved"), _transcript().right(400))
	_check("and the user's is still open", _code().text.contains("# MINE"), _code().text.left(80))


## What the user typed is on disk before Claude reads it, and what is on disk is not lost to a file the dock has not seen.
func _test_saving() -> void:
	var scene := FileAccess.get_file_as_string("res://main.tscn")
	_write("res://second.tscn", RegEx.create_from_string(" uid=\"[^\"]*\"").sub(scene, ""))
	_write("res://look.gdshader", "shader_type canvas_item;\n")
	EditorInterface.edit_script(load("res://main.gd"))
	await get_tree().create_timer(0.5).timeout
	_code().insert_text_at_caret("# TYPED\n")
	await get_tree().process_frame
	_check("a script is saved without an unsaved scene", _dock.Scenes.save().is_empty() and FileAccess.get_file_as_string("res://main.gd").contains("# TYPED"), FileAccess.get_file_as_string("res://main.gd").left(80))
	# The user goes on typing after the save, and after one of their own.
	_code().insert_text_at_caret("# MORE\n")
	_dock.Scenes.refresh()
	_check("typing after a save is no conflict", _dock.Scenes.save().is_empty() and FileAccess.get_file_as_string("res://main.gd").contains("# MORE"))
	_code().insert_text_at_caret("# OWN\n")
	await get_tree().process_frame
	var scripts := EditorInterface.get_script_editor()
	if scripts.has_method("save_all_scripts"):
		scripts.call("save_all_scripts")
	else:
		EditorInterface.save_scene()
	_code().insert_text_at_caret("# LAST\n")
	_dock.Scenes.refresh()
	var own: PackedStringArray = _dock.Scenes.save()
	_check("nor is it after the user's own save", own.is_empty() and FileAccess.get_file_as_string("res://main.gd").contains("# LAST") and _dock.Scenes.left.is_empty(), [own, _dock.Scenes.left])
	# Godot is set not to load changed scripts again.
	var settings := EditorInterface.get_editor_settings()
	settings.set_setting("text_editor/behavior/files/auto_reload_scripts_on_external_change", false)
	_write("res://main.gd", FileAccess.get_file_as_string("res://main.gd") + "# ONLY CLAUDE\n")
	EditorInterface.mark_scene_as_unsaved()
	own = _dock.Scenes.save()
	_check("a script that only Claude changed is no conflict, and stays", (own.is_empty() or not scripts.has_method("get_unsaved_files")) and FileAccess.get_file_as_string("res://main.gd").contains("# ONLY CLAUDE"), own)
	# The user typed something and took it away again: Godot would still save the script.
	_dock.Scenes.save()
	_write("res://same.gd", "extends Node\n")
	EditorInterface.edit_script(load("res://same.gd"))
	await get_tree().create_timer(0.5).timeout
	_code().insert_text_at_caret("x")
	_code().backspace()
	await get_tree().process_frame
	_write("res://same.gd", "extends Node\n# CLAUDE\n")
	own = _dock.Scenes.save()
	_check("a script typed in and put back is not saved over", own.has("res://same.gd") and FileAccess.get_file_as_string("res://same.gd").contains("# CLAUDE"), own)
	_write("res://same.gd", "extends Node\n")
	_dock.Scenes.save()
	# Two scripts with the same text, one of them changed on both sides.
	_write("res://twin.gd", "extends Node\n")
	EditorInterface.edit_script(load("res://twin.gd"))
	await get_tree().create_timer(0.5).timeout
	_code().insert_text_at_caret("# MINE\n")
	await get_tree().process_frame
	_write("res://twin.gd", "extends Node\n# CLAUDE\n")
	own = _dock.Scenes.save()
	_check("nor is one of two alike", own.has("res://twin.gd") and FileAccess.get_file_as_string("res://twin.gd").contains("# CLAUDE"), own)
	_write("res://twin.gd", _code().text)
	_dock.Scenes.save()
	settings.set_setting("text_editor/behavior/files/auto_reload_scripts_on_external_change", true)
	_dock.Scenes.refresh()
	# A scene opened since the last message, changed here and on disk.
	EditorInterface.open_scene_from_path("res://second.tscn")
	await get_tree().create_timer(1.5).timeout
	EditorInterface.get_edited_scene_root().set_meta("mine", true)
	EditorInterface.mark_scene_as_unsaved()
	_write("res://second.tscn", FileAccess.get_file_as_string("res://second.tscn").replace("name=\"Main\"", "name=\"OnDisk\""))
	var both: PackedStringArray = _dock.Scenes.save()
	_check("a scene that was just opened is not saved over", both.has("res://second.tscn") and FileAccess.get_file_as_string("res://second.tscn").contains("OnDisk"), both)
	EditorInterface.reload_scene_from_path("res://second.tscn")
	_dock.Scenes.remember("res://second.tscn")
	# A shader changed here and on disk, and a scene to save beside it.
	EditorInterface.edit_resource(load("res://look.gdshader"))
	await get_tree().create_timer(1.0).timeout
	for code: CodeEdit in EditorInterface.get_base_control().find_children("*", "CodeEdit", true, false):
		if code.text.begins_with("shader_type canvas_item"):
			code.insert_text_at_caret("// MINE\n")
	_write("res://look.gdshader", "shader_type canvas_item;\n// ON DISK\n")
	EditorInterface.mark_scene_as_unsaved()
	both = _dock.Scenes.save()
	_check("nor is a shader", both.has("res://look.gdshader") and FileAccess.get_file_as_string("res://look.gdshader").contains("ON DISK"), both)


func _write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _claudes() -> int:
	return _mine("claude -p --input").size()


## The programs of this test that match, not those of another one beside it, nor the shells that start them.
func _mine(pattern: String) -> Array[int]:
	var found: Array[int] = []
	var home := ("HOME=" + OS.get_environment("HOME")).to_utf8_buffer()
	for entry in DirAccess.get_directories_at("/proc"):
		if not entry.is_valid_int():
			continue
		var command := _read_proc(entry, "cmdline").replace("\n", " ")
		if command.contains(pattern) and not command.begins_with("/bin/") and _read_proc(entry, "environ").split("\n").has(home.get_string_from_utf8()):
			found.append(entry.to_int())
	return found


## A file of /proc, whose length is told as 0, with its zero bytes as ends of lines.
func _read_proc(process: String, name: String) -> String:
	var file := FileAccess.open("/proc/%s/%s" % [process, name], FileAccess.READ)
	if file == null:
		return ""
	var bytes := file.get_buffer(200000)
	for index in bytes.size():
		if bytes[index] == 0:
			bytes[index] = 10
	return bytes.get_string_from_utf8()
