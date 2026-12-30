@tool
extends VBoxContainer
## The dock: puts the chat with Claude Code, Hyperdot's tests, commands and skills, and the editor together.
## Based on Agent Dock by raising-heart (MIT, see LICENSE).

const Claude := preload("claude.gd")
const Hyperdot := preload("hyperdot.gd")
const TestBar := preload("test_bar.gd")
const Transcript := preload("transcript.gd")
const RequestPanel := preload("request_panel.gd")
const WorkList := preload("work_list.gd")
const SuggestionList := preload("suggestion_list.gd")
const AttachmentRow := preload("attachment_row.gd")
const Chats := preload("chats.gd")
const EditorContext := preload("editor_context.gd")
const Pictures := preload("pictures.gd")
const Places := preload("places.gd")
const Scenes := preload("scenes.gd")
const ProgramLocator := preload("program_locator.gd")
const Updater := preload("updater.gd")
const ToolText := preload("tool_text.gd")

const SETTING_PATH := "hyperdot_dock/claude_path"
const SETTING_PWSH := "hyperdot_dock/pwsh_path"
const SETTING_HYPERDOT := "hyperdot_dock/hyperdot_path"
const SETTING_MODEL := "hyperdot_dock/model"
const SETTING_EFFORT := "hyperdot_dock/effort"
const SETTING_MODE := "hyperdot_dock/permission_mode"
const SETTING_CONTEXT := "hyperdot_dock/send_editor_context"
const SETTING_SAVE := "hyperdot_dock/save_scenes_before_sending"
const DEFAULTS := {SETTING_PATH: "", SETTING_PWSH: "", SETTING_HYPERDOT: "", SETTING_MODEL: "", SETTING_EFFORT: "", SETTING_MODE: "default", SETTING_CONTEXT: true, SETTING_SAVE: true}

const MODES := [
	["Ask before changes", "default", "Claude asks before it changes a file or runs a command"],
	["Allow all edits", "acceptEdits", "Claude edits files without asking, and asks before other commands"],
	["Plan first", "plan", "Claude only looks, then shows a plan for you to approve"],
	["Auto", "auto", "A second check by Claude decides what is safe, and asks you about the rest"],
]
## Tools that change no files.
const LOOKING_TOOLS := ["Read", "Glob", "Grep", "WebFetch", "WebSearch", "ToolSearch", "AskUserQuestion", "Skill"]
## How long after a change the editor is refreshed, so that several at once are one.
const REFRESH_SECONDS := 0.5
## Tools that would only clutter the chat.
const HIDDEN_TOOLS := ["ToolSearch"]
## How long Claude gets to stop by itself before it is ended.
const STOP_SECONDS := 5.0
## How many frames the dock must stay in view before it starts its programs.
const SETTLE_FRAMES := 10
const DIFF_LINES := 14
const OUTPUT_LINES := 6

const SYSTEM_NOTE := "You are running inside a chat dock in the Godot editor. The user is looking at the editor next to this chat, so keep replies short and practical. A message may end with a godot_editor_context block describing the open scene, selected nodes and script. The dock shows the user every picture a tool returns to you: after taking a screenshot (Hyperdot's shot command, or a godot MCP tool), Read the picture file so that both of you see it. File names you write as `folder/file.gd:12` become links that open in the editor. When godot MCP tools are available use them: check_scripts after editing GDScript, run_project to test. The editor reloads the files you change by itself. It is already open: never start another one (launch_editor). The user may be playing the game while you work: do not stop their game, and do not start a second one or build while theirs runs, but ask them to stop it first. A running game keeps what it has loaded, so say when they must start it again to see your change. A Godot MCP server serves one client at a time: when it says that another client is connected, that is another Claude, so ask the user to close it or to turn the server off there."

var _claude := Claude.new()
var _hyperdot := Hyperdot.new()
var _was_shown := false
var _is_settling := false
var _is_busy := false
var _is_stopping := false
## Claude Code has begun this chat, so that it can be continued.
var _has_chat := false
var _turn := 0
var _main_screen := ""
var _mode := "default"
var _refresh_timer := Timer.new()
## How to start Claude in the middle of a chat, until it has: with the usual way it would remember what was undone.
var _going_back := PackedStringArray()
## Hyperdot has changed since Claude loaded it.
var _must_reload_kit := false
## The user's messages by id: `{text, after}`, `after` being the last of Claude's before it.
var _messages := {}
## The chat that is shown was too long to read whole: what came before its first messages is not known.
var _is_cut := false
var _last_reply_id := ""
var _streamed := {}
var _stream_id := ""
## The name and file of each tool call, by its id.
var _tools := {}
var _denied_tools := {}
## Files the user attached in this chat: Claude may read them without asking.
var _attached_paths := {}
## What the last pick of a command or skill wrote, for the next pick to replace.
var _picked_prompt := ""
var _sent: Array[String] = []
var _recalled := -1
var _undo_id := ""

## What Claude is doing or, while it does nothing, what it will see of the editor.
var _status: Label
var _stop_button: Button
var _chats_menu: MenuButton
var _settings_menu: MenuButton
var _servers_menu: PopupMenu
var _mode_select: OptionButton
var _model_select: OptionButton
var _effort_select: OptionButton
var _transcript := Transcript.new()
var _work := WorkList.new()
var _requests := RequestPanel.new()
var _suggestions: SuggestionList
var _tokens_label: Label
var _attachments := AttachmentRow.new()
var _prompt_box: TextEdit
var _commands_menu: MenuButton
var _skills_menu: MenuButton
var _send_button: Button
var _undo_menu: PopupMenu
var _undo_confirm: ConfirmationDialog
var _file_dialog: FileDialog
var _picture_window: AcceptDialog


func _ready() -> void:
	_register_settings()
	add_child(_claude)
	add_child(_hyperdot)
	_build_ui()
	_claude.said.connect(_on_said)
	_claude.ended.connect(_on_ended)
	_claude.refused.connect(_on_refused)
	_hyperdot.offers_changed.connect(_fill_offers)
	_hyperdot.kit_changed.connect(func() -> void:
		_must_reload_kit = true
		_reload_kit())
	_hyperdot.updated.connect(func(text: String, is_problem: bool) -> void: _transcript.add_note(text, "error_color" if is_problem else "font_disabled_color"))
	EditorInterface.get_resource_filesystem().filesystem_changed.connect(_hyperdot.refresh)
	_show_welcome()
	visibility_changed.connect(_on_shown)
	_on_shown()


## Starts the programs once the dock is first seen, so an editor that never shows it runs nothing. Godot 4.4 shows every dock for a
## moment while it lays out the editor, so being shown counts only when it lasts.
func _on_shown() -> void:
	if _was_shown or _is_settling or not is_visible_in_tree():
		return
	_is_settling = true
	var frames := 0
	while frames < SETTLE_FRAMES and is_visible_in_tree():
		await get_tree().process_frame
		frames += 1
	_is_settling = false
	# A message sent while it waited has started them.
	if is_visible_in_tree() and not _was_shown:
		_start()


## What comes before the first start of Claude Code.
func _set_up() -> void:
	if _was_shown:
		return
	_was_shown = true
	# Hyperdot, and Claude through it, test with the Godot that is open here.
	if OS.get_environment("GODOT_BIN") == "":
		OS.set_environment("GODOT_BIN", OS.get_executable_path())
	_hyperdot.connect_to(ProgramLocator.find_pwsh(_setting(SETTING_PWSH)), _setting(SETTING_HYPERDOT))


func shutdown() -> void:
	_claude.shutdown()
	_hyperdot.shutdown()


func set_main_screen(screen_name: String) -> void:
	_main_screen = screen_name


# ---------------------------------------------------------------- settings

func _register_settings() -> void:
	var settings := EditorInterface.get_editor_settings()
	for key in DEFAULTS:
		if not settings.has_setting(key):
			settings.set_setting(key, DEFAULTS[key])
		settings.set_initial_value(key, DEFAULTS[key], false)
	for key in [SETTING_PATH, SETTING_PWSH, SETTING_HYPERDOT]:
		settings.add_property_info({"name": key, "type": TYPE_STRING, "hint": PROPERTY_HINT_GLOBAL_FILE, "hint_string": ""})


func _setting(key: String) -> Variant:
	return EditorInterface.get_editor_settings().get_setting(key)


func _save_setting(key: String, value: Variant) -> void:
	EditorInterface.get_editor_settings().set_setting(key, value)


# ---------------------------------------------------------------- UI

func _build_ui() -> void:
	add_theme_constant_override("separation", 6)
	var ui_scale := EditorInterface.get_editor_scale()
	custom_minimum_size = Vector2(260, 200) * ui_scale

	var header := HBoxContainer.new()
	add_child(header)
	_mode_select = _add_select(header, "What Claude may do without asking", _on_mode_selected)
	for mode: Array in MODES:
		_mode_select.add_item(mode[0])
		_mode_select.set_item_tooltip(-1, mode[2])
	_show_mode(_setting(SETTING_MODE))
	_add_button(header, "New", "Start a new chat", _new_chat)
	_chats_menu = _add_menu(header, "Chats ▾", "Go on with an earlier chat about this project")
	_chats_menu.about_to_popup.connect(_fill_chats)
	_chats_menu.get_popup().index_pressed.connect(func(index: int) -> void: _open_chat(_chats_menu.get_popup().get_item_metadata(index)))
	_settings_menu = _add_menu(header, "⋯", "Settings")
	_fill_settings_menu()

	var options := HBoxContainer.new()
	add_child(options)
	_model_select = _add_select(options, "Claude model", _on_model_selected)
	_effort_select = _add_select(options, "Effort: how much Claude thinks before it answers. More is better on hard work, slower, and uses more tokens.", _on_effort_selected)
	_fill_models([])

	var test_bar := TestBar.new(_hyperdot)
	test_bar.update_clicked.connect(_update_hyperdot)
	test_bar.restart_clicked.connect(_restart_with_new_dock)
	add_child(test_bar)

	_transcript.size_flags_vertical = SIZE_EXPAND_FILL
	_transcript.custom_minimum_size = Vector2(0, 120) * ui_scale
	_transcript.undo_clicked.connect(_on_undo_clicked)
	_transcript.picture_clicked.connect(_show_large)
	_transcript.set_drag_forwarding(Callable(), _can_drop, _drop)
	add_child(_transcript)

	_work.visible = false
	_work.stop_clicked.connect(func(id: String) -> void: _claude.ask({"subtype": "stop_task", "task_id": id}))
	add_child(_work)
	_requests.answered.connect(_on_answered)
	add_child(_requests)

	var info := HBoxContainer.new()
	add_child(info)
	_status = Label.new()
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status.size_flags_horizontal = SIZE_EXPAND_FILL
	_tokens_label = Label.new()
	for label: Label in [_status, _tokens_label]:
		label.mouse_filter = MOUSE_FILTER_STOP
		label.add_theme_font_size_override("font_size", int(12 * ui_scale))
		info.add_child(label)
	_stop_button = _add_button(info, "Stop", "Stop Claude's current reply (Esc)", _stop)
	_stop_button.visible = false

	_attachments.visible = false
	add_child(_attachments)

	_prompt_box = TextEdit.new()
	_suggestions = SuggestionList.new(_prompt_box)
	_suggestions.files_wanted.connect(func(text: String) -> void:
		_claude.ask({"subtype": "file_suggestions", "query": text}, func(answer: Dictionary) -> void: _suggestions.show_files(answer.get("suggestions", []))))
	add_child(_suggestions)
	_prompt_box.placeholder_text = "Ask Claude…  / for commands and skills, @ for files"
	_prompt_box.tooltip_text = "Enter sends, Shift+Enter adds a new line, Up brings back what you sent. Paste a picture, or drop files from the FileSystem dock, to attach them."
	_prompt_box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_prompt_box.custom_minimum_size = Vector2(0, 90) * ui_scale
	_prompt_box.gui_input.connect(_on_prompt_input)
	_prompt_box.set_drag_forwarding(Callable(), _can_drop, _drop)
	add_child(_prompt_box)

	var input_row := HBoxContainer.new()
	add_child(input_row)
	_add_button(input_row, "Attach", "Send pictures or other files with your message", func() -> void: _file_dialog.popup_centered_ratio(0.6))
	_commands_menu = _add_offer_menu(input_row, "Commands ▾", "command")
	_skills_menu = _add_offer_menu(input_row, "Skills ▾", "skill")
	_send_button = _add_button(input_row, "Send", "Send (Enter). While Claude works, it reads this at its next step.", _send)
	_send_button.size_flags_horizontal = SIZE_EXPAND | SIZE_SHRINK_END

	_undo_menu = PopupMenu.new()
	_undo_menu.add_item("Undo Claude's file changes since this message")
	_undo_menu.add_item("Go back to before this message, files too")
	_undo_menu.add_item("Go back to before this message, keep the files")
	_undo_menu.index_pressed.connect(_on_undo_picked)
	add_child(_undo_menu)
	_undo_confirm = ConfirmationDialog.new()
	_undo_confirm.title = "Undo Claude's file changes"
	_undo_confirm.ok_button_text = "Undo"
	_undo_confirm.confirmed.connect(_on_undo_confirmed)
	add_child(_undo_confirm)

	_file_dialog = FileDialog.new()
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILES
	_file_dialog.use_native_dialog = true
	_file_dialog.current_dir = ProjectSettings.globalize_path("res://")
	_file_dialog.files_selected.connect(_attach_files)
	add_child(_file_dialog)

	_picture_window = AcceptDialog.new()
	_picture_window.title = "Picture"
	var picture := TextureRect.new()
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_picture_window.add_child(picture)
	add_child(_picture_window)

	var timer := Timer.new()
	timer.timeout.connect(_show_context)
	add_child(timer)
	timer.start(1.0)
	_refresh_timer.one_shot = true
	_refresh_timer.timeout.connect(_refresh_editor)
	add_child(_refresh_timer)


func _add_button(row: Container, text: String, tooltip: String, on_pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.tooltip_text = tooltip
	button.pressed.connect(on_pressed)
	row.add_child(button)
	return button


func _add_menu(row: Container, text: String, tooltip: String) -> MenuButton:
	var menu := MenuButton.new()
	menu.text = text
	menu.tooltip_text = tooltip
	menu.flat = false
	row.add_child(menu)
	return menu


func _add_select(row: Container, tooltip: String, on_selected: Callable) -> OptionButton:
	var select := OptionButton.new()
	select.tooltip_text = tooltip
	select.size_flags_horizontal = SIZE_EXPAND_FILL
	select.clip_text = true
	select.fit_to_longest_item = false
	select.item_selected.connect(on_selected)
	row.add_child(select)
	return select


func _show_welcome() -> void:
	_transcript.add_note("Chat with Claude Code about your game, or ask for changes. It sees the open scene, selected nodes and script (toggle in ⋯), and asks before it changes anything. Uses your own Claude Code login. Unofficial; not affiliated with Anthropic.")


func _show_large(block: Dictionary) -> void:
	(_picture_window.get_child(0, false) as TextureRect).texture = ImageTexture.create_from_image(Pictures.image_from_block(block))
	_picture_window.popup_centered_ratio(0.8)


func _show_status(text: String) -> void:
	if _requests.is_waiting():
		text = "Waiting for you"
	_status.text = text
	_status.tooltip_text = text
	_status.add_theme_color_override("font_color", _transcript.color("accent_color"))


func _show_context() -> void:
	if _is_busy or _requests.is_waiting() or not is_visible_in_tree():
		return
	_show_status("Sees " + EditorContext.summary() if _setting(SETTING_CONTEXT) else "Editor context off")
	_status.add_theme_color_override("font_color", _transcript.color("font_disabled_color"))


# ---------------------------------------------------------------- the settings menu

func _fill_settings_menu() -> void:
	var popup := _settings_menu.get_popup()
	popup.add_check_item("Send editor context (scene, selection, script)")
	popup.add_check_item("Save open scenes before sending")
	popup.set_item_checked(0, _setting(SETTING_CONTEXT))
	popup.set_item_checked(1, _setting(SETTING_SAVE))
	_servers_menu = PopupMenu.new()
	_servers_menu.name = "Servers"
	popup.add_child(_servers_menu)
	popup.add_submenu_item("MCP servers", "Servers")
	popup.index_pressed.connect(_on_setting_pressed)
	_settings_menu.about_to_popup.connect(func() -> void: _claude.ask({"subtype": "mcp_status"}, _fill_servers))
	_servers_menu.index_pressed.connect(func(index: int) -> void:
		_claude.ask({"subtype": "mcp_toggle", "serverName": _servers_menu.get_item_metadata(index), "enabled": not _servers_menu.is_item_checked(index)}))


func _on_setting_pressed(index: int) -> void:
	if index > 1:
		return
	var popup := _settings_menu.get_popup()
	popup.toggle_item_checked(index)
	_save_setting(SETTING_CONTEXT if index == 0 else SETTING_SAVE, popup.is_item_checked(index))
	_show_context()


func _fill_servers(answer: Dictionary) -> void:
	_servers_menu.clear()
	for server: Dictionary in answer.get("mcpServers", []):
		_servers_menu.add_check_item("%s: %s" % [server.name, server.status])
		_servers_menu.set_item_checked(-1, server.status != "disabled")
		_servers_menu.set_item_metadata(-1, server.name)
		_servers_menu.set_item_tooltip(-1, str(server.get("error", "")))
	if _servers_menu.item_count == 0:
		_servers_menu.add_item("None in this project")
		_servers_menu.set_item_disabled(0, true)


# ---------------------------------------------------------------- mode, model, effort and tokens left

func _show_mode(mode: String) -> void:
	_mode = mode
	# A mode the menu does not have, such as one from Claude Code's own settings, leaves it empty.
	_mode_select.select(-1)
	for index in MODES.size():
		if MODES[index][1] == mode:
			_mode_select.select(index)


## Mode, model and effort apply from Claude's next step, also in the middle of a reply.
func _on_mode_selected(index: int) -> void:
	var mode: String = MODES[index][1]
	var keep := func(_answer := {}) -> void:
		_mode = mode
		_save_setting(SETTING_MODE, mode)
	if _claude.is_running():
		_claude.ask({"subtype": "set_permission_mode", "mode": mode}, keep)
	else:
		keep.call()


## Lists the models this login can use, as Claude Code names them; before it has answered, the saved one.
func _fill_models(models: Array) -> void:
	var saved := str(_setting(SETTING_MODEL))
	_model_select.clear()
	if models.is_empty():
		models = [{"value": saved, "displayName": saved.capitalize() if saved else "Default model"}]
	for model: Dictionary in models:
		var value := str(model.get("value", ""))
		_model_select.add_item("Default model" if value == "default" else str(model.get("displayName", value)))
		_model_select.set_item_metadata(-1, model)
		_model_select.set_item_tooltip(-1, str(model.get("description", "")))
		if value == saved:
			_model_select.select(_model_select.item_count - 1)
	_fill_efforts()


func _fill_efforts() -> void:
	var saved := str(_setting(SETTING_EFFORT))
	var levels: Array = _model_select.get_selected_metadata().get("supportedEffortLevels", [saved] if saved else [])
	_effort_select.clear()
	_effort_select.add_item("Default effort")
	_effort_select.set_item_metadata(0, "")
	for level in levels:
		_effort_select.add_item({"xhigh": "Extra high"}.get(level, str(level).capitalize()) + " effort")
		_effort_select.set_item_metadata(-1, level)
		if level == saved:
			_effort_select.select(_effort_select.item_count - 1)
	_effort_select.disabled = levels.is_empty()


func _on_model_selected(_index: int) -> void:
	var value := str(_model_select.get_selected_metadata().get("value", ""))
	_save_setting(SETTING_MODEL, "" if value == "default" else value)
	_fill_efforts()
	_claude.ask({"subtype": "set_model", "model": value}, func(_answer: Dictionary) -> void: _update_tokens())
	_on_effort_selected(0)


func _on_effort_selected(_index: int) -> void:
	var level: String = _effort_select.get_selected_metadata()
	_save_setting(SETTING_EFFORT, level)
	_claude.ask({"subtype": "apply_flag_settings", "settings": {"effortLevel": level if level else null}})


## Asks how much room this chat has left and, on a Claude plan, how much of the plan's limits.
func _update_tokens() -> void:
	if _has_chat:
		_claude.ask({"subtype": "get_context_usage", "detail": "summary"}, func(chat: Dictionary) -> void:
			_claude.ask({"subtype": "get_usage", "skip_behaviors": true}, func(usage: Dictionary) -> void: _show_tokens(chat, usage)))


func _show_tokens(chat: Dictionary, usage: Dictionary) -> void:
	var total := int(chat.get("maxTokens", 0))
	if total == 0:
		return
	var free := 0
	for category: Dictionary in chat.get("categories", []):
		if category.get("kind") == "free":
			free += int(category.get("tokens", 0))
	var short := _short_number(free) + " tokens left"
	var long := PackedStringArray(["This chat: %s of %s tokens used, %s left. When they run out, Claude Code sums the chat up and goes on." % [_short_number(int(chat.get("totalTokens", 0))), _short_number(total), _short_number(free)]])
	var limits: Variant = usage.get("rate_limits")
	if limits is Dictionary:
		for window: Array in [["five_hour", "5-hour limit"], ["seven_day", "Weekly limit"]]:
			var limit: Variant = limits.get(window[0])
			if limit is Dictionary and limit.get("utilization") != null:
				var left := "%d%% left" % maxi(0, 100 - int(limit.utilization))
				long.append("%s of your plan: %s" % [window[1], left])
				if window[0] == "five_hour":
					short += " · plan " + left
	elif usage.get("session") is Dictionary:
		long.append("Cost so far: $%.2f" % float(usage.session.get("total_cost_usd", 0.0)))
	_tokens_label.text = short
	_tokens_label.tooltip_text = "\n".join(long)
	_tokens_label.add_theme_color_override("font_color", _transcript.color("font_disabled_color" if free > total / 10 else "warning_color"))


static func _short_number(count: int) -> String:
	if count >= 1000000:
		return "%.1fM" % (count / 1000000.0)
	return "%dk" % roundi(count / 1000.0) if count >= 1000 else str(count)


# ---------------------------------------------------------------- Hyperdot's commands and skills

func _add_offer_menu(row: Container, title: String, kind: String) -> MenuButton:
	var menu := _add_menu(row, title, "Put one of Hyperdot's %ss in your message" % kind)
	menu.disabled = true
	var popup := menu.get_popup()
	# Godot versions without the search bar jump to an item by its first letters.
	if "search_bar_enabled" in popup:
		popup.set("search_bar_enabled", true)
	popup.index_pressed.connect(func(index: int) -> void: _pick(popup.get_item_metadata(index)))
	return menu


func _update_hyperdot() -> void:
	if _is_busy:
		_transcript.add_note("Claude is using Hyperdot. Update it when Claude is done.")
		return
	_hyperdot.update(ProgramLocator.find_claude(_setting(SETTING_PATH)))


func _restart_with_new_dock() -> void:
	if _is_busy:
		_transcript.add_note("Restart when Claude is done.")
		return
	# The restart saves everything.
	Scenes.refresh()
	var both := Scenes.save()
	if both:
		_transcript.add_note("Not restarted: %s was changed by you and on disk. Choose in Godot's question which to keep, then press Restart again." % ", ".join(both), "warning_color")
		return
	var reason := Updater.replace_dock(_hyperdot.kit_folder())
	if reason:
		_transcript.add_note("The dock was not updated. " + reason, "error_color")
	else:
		_hyperdot.new_dock = ""
		_hyperdot.status_changed.emit()
		_transcript.add_note("The new dock is in place. Restart Godot to use it.")
		EditorInterface.restart_editor(true)


## Makes Claude load Hyperdot's changed skills, agents and hooks, in the same chat, once it is not working.
func _reload_kit() -> void:
	if not _must_reload_kit or _is_busy:
		return
	_must_reload_kit = false
	if _claude.is_running() and _hyperdot.is_plugin():
		_claude.ask({"subtype": "reload_plugins"}, func(answer: Dictionary) -> void: _suggestions.commands = answer.get("commands", _suggestions.commands))


func _fill_offers() -> void:
	_commands_menu.get_popup().clear()
	_skills_menu.get_popup().clear()
	for offer in _hyperdot.offers:
		var popup := (_commands_menu if offer.kind == "command" else _skills_menu).get_popup()
		var summary := str(offer.get("summary", ""))
		popup.add_item("%s: %s" % [offer.name, summary if summary.length() <= 60 else summary.left(59).strip_edges() + "…"])
		popup.set_item_metadata(-1, offer)
		popup.set_item_tooltip(-1, summary)
	_commands_menu.disabled = _commands_menu.get_popup().item_count == 0
	_skills_menu.disabled = _skills_menu.get_popup().item_count == 0


## Puts the pick before what is typed, in place of an earlier pick. Nothing is sent.
func _pick(offer: Dictionary) -> void:
	var draft := _prompt_box.text
	if _picked_prompt and draft.begins_with(_picked_prompt):
		draft = draft.substr(_picked_prompt.length())
	_picked_prompt = _hyperdot.prompt_for(offer)
	_set_prompt(_picked_prompt + draft)


func _set_prompt(text: String) -> void:
	_prompt_box.text = text
	_prompt_box.set_caret_line(_prompt_box.get_line_count() - 1)
	_prompt_box.set_caret_column(_prompt_box.get_line(_prompt_box.get_line_count() - 1).length())
	_prompt_box.grab_focus()


# ---------------------------------------------------------------- writing and sending

func _on_prompt_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_paste") and DisplayServer.clipboard_has_image() and not DisplayServer.clipboard_has():
		_prompt_box.accept_event()
		_attachments.add_picture(DisplayServer.clipboard_get_image())
		return
	var key := event as InputEventKey
	if key == null or not key.pressed:
		return
	if _suggestions.handle_key(key):
		_prompt_box.accept_event()
	elif key.keycode in [KEY_ENTER, KEY_KP_ENTER] and not key.shift_pressed and not key.echo:
		_prompt_box.accept_event()
		_send()
	elif key.keycode == KEY_ESCAPE and _is_busy:
		_prompt_box.accept_event()
		_stop()
	elif key.keycode in [KEY_UP, KEY_DOWN] and _recall(-1 if key.keycode == KEY_UP else 1):
		_prompt_box.accept_event()


## Brings back what was sent before, while the box is empty or still shows such a message.
func _recall(step: int) -> bool:
	var is_showing := _recalled >= 0 and _recalled < _sent.size() and _prompt_box.text == _sent[_recalled]
	if not is_showing:
		if _prompt_box.text or step > 0:
			return false
		_recalled = _sent.size()
	if _recalled + step < 0:
		return false
	_recalled += step
	_set_prompt(_sent[_recalled] if _recalled < _sent.size() else "")
	return true


func _attach_files(paths: PackedStringArray) -> void:
	for path in paths:
		if not _attachments.add_file(ProjectSettings.globalize_path(path)):
			_transcript.add_note("Could not attach %s." % path.trim_suffix("/").get_file(), "error_color")


func _can_drop(_at_position: Vector2, data: Variant) -> bool:
	return data is Dictionary and data.get("type") in ["files", "files_and_dirs"]


func _drop(_at_position: Vector2, data: Variant) -> void:
	_attach_files(PackedStringArray(data.files))


func _send() -> void:
	var text := _prompt_box.text.strip_edges()
	if text == "" and _attachments.items.is_empty() or not (_claude.is_running() or _start()):
		return
	_refresh_editor()
	if _setting(SETTING_SAVE):
		for path in Scenes.save():
			_transcript.add_note("%s was not saved: you and Claude both changed it. Godot asks which to keep." % path, "warning_color")
		if Scenes.left:
			_transcript.add_note("Claude does not see your last changes to %s: the dock cannot save that for you. Save it in its editor." % ", ".join(Scenes.left), "warning_color")

	# Claude Code knows a slash command only as the first text, after any pictures; its own take no editor details.
	var wants_context: bool = _setting(SETTING_CONTEXT) and (not text.begins_with("/") or text.begins_with("/hyperdot:"))
	var content := []
	var paths := PackedStringArray()
	for item in _attachments.items:
		if item.block:
			content.append(item.block)
		if item.path:
			paths.append(item.path)
	var message := text if text else "See what I attached."
	if paths:
		message += "\n\nAttached files:\n" + "\n".join(paths)
	if wants_context:
		message += "\n\n" + EditorContext.block(_main_screen)
	content.append({"type": "text", "text": message})

	var id := Claude.new_id()
	if not _claude.send(content, id):
		_transcript.add_note("Could not reach Claude. Try again or start a new chat.", "error_color")
		return
	_messages[id] = {"text": text, "after": _last_reply_id}
	_transcript.add_user(text, id)
	for item in _attachments.items:
		if item.block:
			_transcript.add_picture(item.block, item.name)
		else:
			_transcript.add_note("Attached " + item.name)
	if _is_busy:
		_transcript.add_note("(Claude reads this at its next step)")
	for path in paths:
		_attached_paths[path] = true
	_attachments.clear()
	_sent.append(text)
	_recalled = -1
	_prompt_box.text = ""
	_picked_prompt = ""
	_work.clear_finished()
	_set_busy(true)


func _set_busy(is_busy: bool) -> void:
	if is_busy and not _is_busy:
		_turn += 1
		_show_status("Thinking…")
	_is_busy = is_busy
	_is_stopping = false
	_stop_button.disabled = false
	_stop_button.visible = is_busy
	_show_context()
	_reload_kit()


## Asks Claude to stop, which ends its commands too and keeps the chat; ends the program if it does not.
func _stop() -> void:
	if not _is_busy or _is_stopping:
		return
	_is_stopping = true
	_stop_button.disabled = true
	_show_status("Stopping…")
	_claude.ask({"subtype": "interrupt"})
	var turn := _turn
	await get_tree().create_timer(STOP_SECONDS).timeout
	if _is_stopping and turn == _turn:
		_claude.kill()


# ---------------------------------------------------------------- chats

## Starts Claude Code; `extra` says which chat to go on with, else the one that is open.
func _start(extra := PackedStringArray()) -> bool:
	_set_up()
	var program := ProgramLocator.find_claude(_setting(SETTING_PATH))
	if program == "":
		_transcript.add_note("Claude Code was not found on this computer. Install it (https://claude.com/claude-code), run \"claude auth login\" once in a terminal, then try again. If it is in an unusual place, set Editor Settings > Hyperdot Dock > Claude Path.", "error_color")
		return false
	var options := PackedStringArray(["--permission-mode", _setting(SETTING_MODE), "--append-system-prompt", SYSTEM_NOTE])
	for option: Array in [["--model", SETTING_MODEL], ["--effort", SETTING_EFFORT]]:
		if _setting(option[1]):
			options.append_array([option[0], _setting(option[1])])
	if _hyperdot.is_plugin():
		options.append_array(["--plugin-dir", _hyperdot.kit_folder()])
	if extra:
		_going_back = extra
	if _going_back:
		options.append_array(_going_back)
	elif _has_chat:
		options.append_array(["--resume", _claude.session_id])
	var error := _claude.start(program, options)
	if error != OK:
		_transcript.add_note("Could not start Claude Code at %s (error %d)." % [program, error], "error_color")
		return false
	_show_mode(_setting(SETTING_MODE))
	_claude.ask({"subtype": "initialize"}, func(answer: Dictionary) -> void:
		_fill_models(answer.get("models", []))
		_suggestions.commands = answer.get("commands", []))
	return true


## Ends the program and what belongs to its chat, but not what the transcript shows.
func _leave_chat() -> void:
	_claude.shutdown()
	_requests.withdraw_all()
	_work.reset()
	_going_back.clear()
	_has_chat = false
	_tokens_label.text = ""
	_set_busy(false)


func _forget_chat() -> void:
	_messages.clear()
	_is_cut = false
	_last_reply_id = ""
	_attached_paths.clear()
	_streamed.clear()
	_tools.clear()
	_transcript.reset()


func _new_chat() -> void:
	_leave_chat()
	_forget_chat()
	_show_welcome()
	_start()


func _fill_chats() -> void:
	var popup := _chats_menu.get_popup()
	popup.clear()
	for chat in Chats.list():
		var date := Time.get_datetime_dict_from_unix_time(chat.time + Time.get_time_zone_from_system().bias * 60)
		popup.add_item("%02d-%02d %02d:%02d  %s" % [date.month, date.day, date.hour, date.minute, chat.title.left(60)])
		popup.set_item_metadata(-1, chat.id)
		popup.set_item_disabled(-1, _has_chat and chat.id == _claude.session_id)
	if popup.item_count == 0:
		popup.add_item("No earlier chats")
		popup.set_item_disabled(0, true)


func _open_chat(id: String) -> void:
	_leave_chat()
	_forget_chat()
	_is_cut = Chats.is_cut(id)
	for message in Chats.read(id):
		_show_old(message)
	_transcript.end_stream()
	_transcript.add_note("(you are back in this chat)")
	_claude.session_id = id
	_has_chat = true
	_start()


func _show_old(message: Dictionary) -> void:
	var content: Variant = message.get("message", {}).get("content")
	if message.type == "assistant":
		_on_assistant(message)
		return
	var text := Chats.typed_text(content)
	var id := str(message.get("uuid", ""))
	if text:
		_messages[id] = {"text": text, "after": _last_reply_id}
		_transcript.add_user(text, id)
		for block: Variant in content if content is Array else []:
			if block.get("type") == "image":
				_transcript.add_picture(block, "")
	message["tool_use_result"] = message.get("toolUseResult")
	_on_tool_results(message)


func _on_undo_clicked(id: String) -> void:
	if _is_busy:
		_transcript.add_note("Stop Claude first, or wait until it is done.", "warning_color")
		return
	_undo_id = id
	_undo_menu.position = Vector2i(_transcript.get_screen_position() + _transcript.get_local_mouse_position())
	_undo_menu.popup()


func _on_undo_picked(index: int) -> void:
	if index > 0 and _is_cut and not _messages[_undo_id].after:
		_transcript.add_note("The dock has read only the end of this long chat, so it cannot go back to before this message. A later one works.", "warning_color")
		return
	if index == 2:
		_go_back(_undo_id)
		return
	if not _claude.is_running() and not _start():
		return
	var id := _undo_id
	_claude.ask({"subtype": "rewind_files", "user_message_id": id, "dry_run": true}, func(answer: Dictionary) -> void:
		var files := PackedStringArray()
		for file in answer.get("filesChanged", []):
			files.append(Places.short(str(file)))
		if not answer.get("canRewind", false):
			_transcript.add_note("The files cannot be put back: %s" % answer.get("error", "Claude Code kept no copy of them"), "error_color")
		elif files.is_empty():
			_transcript.add_note("Claude changed no files since then.")
			if index == 1:
				_go_back(id)
		else:
			_undo_confirm.dialog_text = "These files become as they were before the message. Your own changes to them since then go too.\n\n%s%s" % ["\n".join(files.slice(0, 15)), "\nand %d more" % (files.size() - 15) if files.size() > 15 else ""]
			_undo_confirm.set_meta("undo", [id, index])
			_undo_confirm.popup_centered())


func _on_undo_confirmed() -> void:
	var id: String = _undo_confirm.get_meta("undo")[0]
	var index: int = _undo_confirm.get_meta("undo")[1]
	if _is_busy or not _messages.has(id):
		return
	_claude.ask({"subtype": "rewind_files", "user_message_id": id}, func(answer: Dictionary) -> void:
		if not answer.get("canRewind", false):
			_transcript.add_note("The files could not be put back: %s" % answer.get("error", "Claude Code kept no copy of them"), "error_color")
			return
		_refresh_editor()
		var left := maxi(int(answer.get("skippedLinks", 0)), int(answer.get("skippedForFailedBackup", 0)))
		if index == 1:
			_go_back(id)
		else:
			_transcript.add_note("Claude's file changes since \"%s\" are undone. What its commands changed is not." % _messages[id].text.left(40))
		if left:
			_transcript.add_note("%d files were left as they are: Claude Code could not put them back safely." % left, "warning_color"))


## Goes on from before a message, whose text returns to the message box.
func _go_back(id: String) -> void:
	var message: Dictionary = _messages[id]
	var session := _claude.session_id
	_leave_chat()
	_transcript.go_back(id)
	_last_reply_id = message.after
	if message.after:
		_has_chat = true
		_start(PackedStringArray(["--resume", session, "--resume-session-at", message.after, "--fork-session"]))
	else:
		_start()
	_set_prompt(message.text)


# ---------------------------------------------------------------- what Claude Code says

func _on_said(message: Dictionary) -> void:
	match str(message.get("type", "")):
		"system":
			_on_system(message)
		"stream_event":
			_on_stream_event(message)
		"assistant":
			_on_assistant(message)
		"user":
			_on_tool_results(message)
		"control_request":
			_on_request(str(message.get("request_id", "")), message.get("request", {}))
		"control_cancel_request":
			_requests.withdraw(str(message.get("request_id", "")))
		"conversation_reset":
			_forget_chat()
			_work.reset()
		"rate_limit_event":
			var limit: Dictionary = message.get("rate_limit_info", {})
			if limit.get("status") == "rejected":
				var time := Time.get_time_dict_from_unix_time(int(limit.get("resetsAt", 0)) + Time.get_time_zone_from_system().bias * 60)
				_transcript.add_note("Your plan's limit is reached. It resets at %02d:%02d." % [time.hour, time.minute], "warning_color")
		"result":
			_on_result(message)


func _on_system(message: Dictionary) -> void:
	match str(message.get("subtype", "")):
		"init":
			_has_chat = true
			_going_back.clear()
			_show_mode(str(message.get("permissionMode", _mode)))
			# Claude Code also starts by itself, when a background task is done.
			_set_busy(true)
		"status":
			if message.get("status") == "compacting":
				_show_status("Summing up the chat…")
			if message.get("permissionMode"):
				_show_mode(message.permissionMode)
			if message.get("compact_error"):
				_transcript.add_note(str(message.compact_error), "error_color")
		"compact_boundary":
			_transcript.add_note("(the chat was summed up to make room)")
		"thinking_tokens":
			_show_status("Thinking… %s tokens" % _short_number(int(message.get("estimated_tokens", 0))))
		"api_retry":
			_show_status("Claude's server does not answer; try %d of %d" % [message.get("attempt", 1), message.get("max_retries", 1)])
		"background_tasks_changed":
			_work.set_background(message.get("tasks", []))
		"task_progress":
			_work.set_progress(str(message.get("task_id", "")), str(message.get("summary", message.get("last_tool_name", ""))))
		"commands_changed":
			_suggestions.commands = message.get("commands", [])
		"permission_denied":
			_transcript.add_note("✗ %s was not allowed: %s" % [ToolText.short_name(str(message.get("tool_name", ""))), message.get("message", "")], "warning_color")
		"informational", "local_command_output":
			_transcript.add_note(str(message.get("content", "")))


func _on_stream_event(message: Dictionary) -> void:
	if message.get("parent_tool_use_id") != null:
		return
	var event: Dictionary = message.get("event", {})
	match str(event.get("type", "")):
		"message_start":
			_transcript.end_stream()
			_stream_id = str(event.get("message", {}).get("id", ""))
		"content_block_delta":
			var delta: Dictionary = event.get("delta", {})
			if delta.get("type") == "text_delta":
				_show_status("Writing…")
				_transcript.stream(str(delta.get("text", "")))
				_streamed[_stream_id] = true
		"message_stop":
			_transcript.end_stream()


func _on_assistant(message: Dictionary) -> void:
	var said: Dictionary = message.get("message", {})
	var is_nested := message.get("parent_tool_use_id") != null
	if not is_nested:
		_last_reply_id = str(message.get("uuid", ""))
	for block: Dictionary in said.get("content", []):
		match str(block.get("type", "")):
			"text":
				if not is_nested and not _streamed.has(str(said.get("id", ""))):
					_transcript.add_markdown(str(block.get("text", "")))
			"thinking":
				if not is_nested and block.get("thinking"):
					_transcript.add_progress(str(block.thinking).strip_edges())
			"tool_use":
				var tool := str(block.get("name", ""))
				var input: Dictionary = block.get("input", {})
				_tools[str(block.get("id", ""))] = {"name": tool, "file": str(input.get("file_path", "")).get_file()}
				if not is_nested:
					_work.follow_tool(tool, input)
				if tool not in HIDDEN_TOOLS:
					_transcript.add_tool(tool, input, is_nested)


func _on_tool_results(message: Dictionary) -> void:
	var content: Variant = message.get("message", {}).get("content", [])
	if not content is Array:
		return
	for block: Variant in content:
		if not block is Dictionary or block.get("type") != "tool_result":
			continue
		var tool: Dictionary = _tools.get(str(block.get("tool_use_id", "")), {"name": "tool", "file": ""})
		if block.get("is_error", false):
			if not _denied_tools.has(str(block.get("tool_use_id", ""))):
				_transcript.add_note("  ✗ %s: %s" % [ToolText.short_name(tool.name), ToolText.result_text(block.get("content")).left(300)], "error_color")
			continue
		if tool.name not in LOOKING_TOOLS and _is_busy:
			_refresh_timer.start(REFRESH_SECONDS)
		if block.get("content") is Array:
			for part: Variant in block.content:
				if part is Dictionary and part.get("type") == "image":
					_transcript.add_picture(part, tool.file)
		var result: Variant = message.get("tool_use_result")
		if result is Dictionary and message.get("parent_tool_use_id") == null:
			_show_result(tool.name, result)


## What a tool changed in a file, or the end of what a command wrote.
func _show_result(tool: String, result: Dictionary) -> void:
	var lines: Array[Dictionary] = []
	if tool in ["Edit", "MultiEdit", "Write"]:
		lines = ToolText.patch_lines(result.get("structuredPatch", []))
		if lines.is_empty():
			lines = ToolText.preview("Write", {"content": str(result.get("content", ""))})
		_transcript.add_lines(lines, DIFF_LINES)
	elif tool in ["Bash", "PowerShell"]:
		var output := str(result.get("stdout", "")).strip_edges()
		if output:
			var all := output.split("\n")
			var shown := "\n".join(all.slice(-OUTPUT_LINES))
			_transcript.add_note(("… %d lines before\n" % (all.size() - OUTPUT_LINES) if all.size() > OUTPUT_LINES else "") + shown)


func _on_result(message: Dictionary) -> void:
	_transcript.end_stream()
	var was_stopping := _is_stopping
	_set_busy(false)
	var text := str(message.get("result", ""))
	if was_stopping:
		_transcript.add_note("Stopped.")
	elif text.contains("Not logged in"):
		_transcript.add_note("To log in, open a terminal and run  claude auth login  once. Then send your message again.", "error_color")
	elif message.get("is_error", false):
		_transcript.add_note("Claude stopped with an error: %s" % (text if text else ", ".join(PackedStringArray(message.get("errors", [])))).left(300), "error_color")
	else:
		_transcript.add_note("done · %.1f s" % (float(message.get("duration_ms", 0)) / 1000.0))
	_refresh_editor()
	_update_tokens()
	_call_user()


func _on_ended(reason: String) -> void:
	_transcript.end_stream()
	_requests.withdraw_all()
	_work.reset()
	if _is_stopping:
		_transcript.add_note("Stopped.")
	elif _is_busy or reason:
		_transcript.add_note("Claude Code ended. %s" % reason, "error_color")
	_set_busy(false)
	_refresh_editor()


func _on_refused(reason: String) -> void:
	_transcript.add_note("Claude Code refused: %s" % reason, "error_color")
	_show_mode(_mode)


# ---------------------------------------------------------------- what Claude waits for

func _on_request(id: String, request: Dictionary) -> void:
	match str(request.get("subtype", "")):
		"can_use_tool":
			var wanted := str(request.get("input", {}).get("file_path", ""))
			if OS.get_name() == "Windows":
				wanted = wanted.replace("\\", "/")
			if request.get("tool_name") == "Read" and _attached_paths.has(wanted):
				_claude.answer(id, {"behavior": "allow", "updatedInput": request.input})
				return
			if request.get("tool_name") == "ExitPlanMode":
				_transcript.add_markdown(str(request.get("input", {}).get("plan", "")))
		"elicitation":
			pass
		_:
			# Answered, so that Claude Code does not wait for it.
			_claude.refuse(id, "Not supported by the Godot dock")
			return
	_requests.add(id, request)
	_show_status("")
	_call_user()


func _on_answered(request: Dictionary, response: Dictionary, note: String, is_yes: bool) -> void:
	_claude.answer(request.id, response)
	if not is_yes:
		_denied_tools[str(request.request.get("tool_use_id", ""))] = true
	_transcript.add_note("  " + note, "success_color" if is_yes else "error_color")
	_show_status("Working…")


## Makes the editor's icon ask for attention when the user is elsewhere.
func _call_user() -> void:
	if not EditorInterface.get_base_control().get_window().has_focus():
		DisplayServer.window_request_attention()


# ---------------------------------------------------------------- keeping the editor in step

func _refresh_editor() -> void:
	for path in Scenes.refresh():
		_transcript.add_note("Reloaded %s (changed by Claude)." % path)
