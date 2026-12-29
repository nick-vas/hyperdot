@tool
extends PanelContainer
## What Claude waits for: leave to use a tool, a plan to approve, questions with choices, or a form from an MCP server.
## Several can wait at once; the oldest is shown.

## The user's answer to a request (`{id, request}`), in the form Claude Code expects, and what to note in the chat.
signal answered(request: Dictionary, response: Dictionary, note: String, is_yes: bool)

const ToolText := preload("tool_text.gd")
const MAX_LINES := 200
## The most of the dock's height it takes.
const MAX_SHARE := 0.55
## How long new buttons wait: a second click on one must not answer the next request, which nobody has read.
const GUARD_SECONDS := 0.5

var _waiting: Array[Dictionary] = []
var _box: VBoxContainer
## The part of the box that scrolls, so that a long question leaves room for the rest of the dock.
var _body: VBoxContainer
## What reads each question's or field's answer; null while it has none.
var _readers := {}


func _ready() -> void:
	visible = false
	var style := StyleBoxFlat.new()
	style.bg_color = get_theme_color("accent_color", "Editor").darkened(0.6)
	style.border_color = get_theme_color("accent_color", "Editor")
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	style.set_content_margin_all(8)
	add_theme_stylebox_override("panel", style)


func is_waiting() -> bool:
	return not _waiting.is_empty()


## `request` is Claude Code's own: `can_use_tool` or `elicitation`.
func add(id: String, request: Dictionary) -> void:
	_waiting.append({"id": id, "request": request})
	if _waiting.size() == 1:
		_show()


func withdraw(id: String) -> void:
	var is_shown: bool = is_waiting() and _waiting[0].id == id
	_waiting = _waiting.filter(func(one: Dictionary) -> bool: return one.id != id)
	if is_shown:
		_show()


func withdraw_all() -> void:
	_waiting.clear()
	_show()


func _show() -> void:
	if _box:
		_box.queue_free()
		_box = null
	_readers.clear()
	visible = is_waiting()
	if not visible:
		return
	_box = VBoxContainer.new()
	add_child(_box)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	_box.add_child(scroll)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.minimum_size_changed.connect(func() -> void: scroll.custom_minimum_size.y = minf(_body.get_combined_minimum_size().y, get_parent_control().size.y * MAX_SHARE))
	scroll.add_child(_body)
	var request: Dictionary = _waiting[0].request
	if request.subtype == "elicitation":
		_show_form(request)
	elif request.tool_name == "AskUserQuestion":
		_show_questions(request.input)
	elif request.tool_name == "ExitPlanMode":
		_show_plan(request.input)
	else:
		_show_permission(request)


func _finish(response: Dictionary, note: String, is_yes: bool) -> void:
	var request: Dictionary = _waiting.pop_front()
	answered.emit(request, response, note, is_yes)
	_show()


# ---------------------------------------------------------------- permissions and plans

func _show_permission(request: Dictionary) -> void:
	_add_text("Claude wants to %s" % ToolText.describe(request.tool_name, request.input))
	if request.get("decision_reason"):
		_add_text(str(request.decision_reason), "warning_color")
	var preview := ToolText.preview(request.tool_name, request.input)
	if preview:
		var shown := RichTextLabel.new()
		shown.bbcode_enabled = true
		shown.selection_enabled = true
		shown.text = ToolText.colored(preview, MAX_LINES, get_theme_color("success_color", "Editor"), get_theme_color("error_color", "Editor"))
		shown.fit_content = true
		_use_code_font(shown)
		_body.add_child(shown)
	var tool := ToolText.short_name(request.tool_name)
	var row := _add_row()
	_add_button(row, "Allow", func() -> void: _allow(request.input, [], "✓ allowed " + tool))
	var suggestions: Array = request.get("permission_suggestions", [])
	if suggestions and not request.get("suppress_always_allow_rule", false):
		var words := _describe_rules(suggestions)
		if words.size() > 1:
			for word in words:
				_add_text("• " + word, "font_disabled_color")
		var always := _add_button(_box, words[0] if words.size() == 1 else "Allow, and do all %d of these" % words.size(), func() -> void: _allow(request.input, suggestions, "✓ allowed " + tool + ", and from now on"))
		always.tooltip_text = "\n".join(words)
		always.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		always.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_add_deny(row, "Deny", "The user denied this.", "✗ denied " + tool)


func _show_plan(input: Dictionary) -> void:
	_add_text("Carry out this plan?")
	var row := _add_row()
	_add_button(row, "Yes", func() -> void: _allow(input, [{"type": "setMode", "mode": "default", "destination": "session"}], "✓ plan approved"))
	_add_button(row, "Yes, and allow all edits", func() -> void: _allow(input, [{"type": "setMode", "mode": "acceptEdits", "destination": "session"}], "✓ plan approved, with all edits allowed"))
	_add_deny(row, "Keep planning", "The user wants to keep planning.", "✗ kept planning")


func _allow(input: Dictionary, updates: Array, note: String) -> void:
	var response := {"behavior": "allow", "updatedInput": input}
	if updates:
		response["updatedPermissions"] = updates
	_finish(response, note, true)


## A button that says no, and a box to say what to do instead.
func _add_deny(row: Container, title: String, message: String, note: String) -> void:
	var instead := LineEdit.new()
	instead.placeholder_text = "No: tell Claude what to do instead, then Enter"
	_box.add_child(instead)
	var deny := func(_text := "") -> void:
		var said := instead.text.strip_edges()
		_finish({"behavior": "deny", "message": said if said else message}, note + (": " + said if said else ""), false)
	instead.text_submitted.connect(deny)
	_add_button(row, title, deny)


## What "always allow" would change, in words, one for each change.
static func _describe_rules(updates: Array) -> PackedStringArray:
	var words := PackedStringArray()
	for update: Dictionary in updates:
		var where: String = {"session": "in this chat", "cliArg": "in this chat", "userSettings": "in all your projects"}.get(update.get("destination"), "in this project")
		match update.get("type"):
			"setMode":
				words.append("Allow all edits " + where if update.get("mode") == "acceptEdits" else "Change to %s %s" % [update.get("mode"), where])
			"addRules", "replaceRules", "removeRules":
				var verb: String = {"allow": "Always allow", "deny": "Always deny", "ask": "Always ask before"}.get(update.get("behavior", "allow"), "Change the rule for")
				if update.type == "removeRules":
					verb = "Remove the rule for"
				for rule: Dictionary in update.get("rules", []):
					var tool := ToolText.short_name(str(rule.get("toolName", "")))
					words.append("%s %s %s" % [verb, "%s(%s)" % [tool, rule.ruleContent] if rule.get("ruleContent") else tool, where])
				if update.type == "replaceRules":
					words.append("Drop the other such rules " + where)
			"addDirectories", "removeDirectories":
				words.append("%s the folder %s %s" % ["Allow" if update.type == "addDirectories" else "No longer allow", ", ".join(PackedStringArray(update.get("directories", []))), where])
			_:
				words.append("%s: %s" % [update.get("type"), JSON.stringify(update)])
	return words if words else PackedStringArray(["Always allow this"])


# ---------------------------------------------------------------- questions

func _show_questions(input: Dictionary) -> void:
	for question: Dictionary in input.get("questions", []):
		_add_text(str(question.get("question", "")))
		_readers[str(question.get("question", ""))] = _add_choices(question)
	var row := _add_row()
	_add_button(row, "Answer", func() -> void:
		var answers := _read_all()
		if answers.size() < _readers.size():
			return
		var notes := PackedStringArray()
		for question in answers:
			notes.append("%s → %s" % [question, answers[question]])
		_finish({"behavior": "allow", "updatedInput": input.merged({"answers": answers})}, "\n".join(notes), true))
	_add_button(row, "Skip", func() -> void: _finish({"behavior": "deny", "message": "The user did not want to answer. Go on with your own best choice, and say which it was."}, "✗ skipped the question", false))


## The choices of one question; returns what reads the answer.
func _add_choices(question: Dictionary) -> Callable:
	var group := ButtonGroup.new()
	var boxes: Array[CheckBox] = []
	var preview := RichTextLabel.new()
	preview.fit_content = true
	_use_code_font(preview)
	preview.visible = false
	for option: Dictionary in question.get("options", []):
		var box := CheckBox.new()
		box.text = str(option.get("label", ""))
		box.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		if not question.get("multiSelect", false):
			box.button_group = group
		if option.get("preview"):
			var show_preview := func() -> void:
				preview.clear()
				preview.push_mono()
				preview.add_text(str(option.preview))
				preview.pop()
				preview.visible = true
			box.mouse_entered.connect(show_preview)
			box.focus_entered.connect(show_preview)
		_body.add_child(box)
		boxes.append(box)
		if option.get("description"):
			_add_text(str(option.description), "font_disabled_color")
	_body.add_child(preview)
	var other := LineEdit.new()
	other.placeholder_text = "Or type your own answer"
	_body.add_child(other)
	return func() -> Variant:
		var picked := PackedStringArray()
		for box in boxes:
			if box.button_pressed:
				picked.append(box.text)
		var own := other.text.strip_edges()
		if own:
			# One answer only: typing replaces the choice.
			if not question.get("multiSelect", false):
				picked.clear()
			picked.append(own)
		if picked.is_empty():
			other.grab_focus()
			return null
		return ", ".join(picked)


# ---------------------------------------------------------------- forms

func _show_form(request: Dictionary) -> void:
	_add_text("%s asks: %s" % [request.get("mcp_server_name", "A server"), request.get("message", "")])
	var row: HFlowContainer
	if request.get("mode") == "url":
		_add_text(str(request.get("url", "")), "font_disabled_color")
		row = _add_row()
		_add_button(row, "Open the page", func() -> void:
			var url := str(request.get("url", ""))
			if not (url.begins_with("https://") or url.begins_with("http://")):
				_finish({"action": "decline"}, "✗ not a web page: " + url, false)
				return
			OS.shell_open(url)
			_finish({"action": "accept"}, "✓ opened the page", true))
	else:
		var schema: Dictionary = request.get("requested_schema", {})
		var fields: Dictionary = schema.get("properties", {})
		for name: String in request.get("property_order", fields.keys()):
			_readers[name] = _add_field(name, fields.get(name, {}), schema.get("required", []).has(name))
		row = _add_row()
		_add_button(row, "Send", func() -> void:
			var content := _read_all()
			for name in schema.get("required", []):
				if not content.has(name):
					return
			_finish({"action": "accept", "content": content}, "✓ form sent", true))
	_add_button(row, "Decline", func() -> void: _finish({"action": "decline"}, "✗ declined", false))


## One field of a form; returns what reads its value.
func _add_field(name: String, field: Dictionary, is_required: bool) -> Callable:
	var title := str(field.get("title", name)) + ("" if is_required else " (optional)")
	if field.get("type") == "boolean":
		var box := CheckBox.new()
		box.text = title
		box.button_pressed = field.get("default", false)
		_body.add_child(box)
		return func() -> Variant: return box.button_pressed
	_add_text(title)
	if field.get("description"):
		_add_text(str(field.description), "font_disabled_color")
	if field.has("enum"):
		var select := OptionButton.new()
		for value in field.enum:
			select.add_item(str(value))
			if value == field.get("default"):
				select.select(select.item_count - 1)
		_body.add_child(select)
		return func() -> Variant: return field.enum[select.selected]
	var edit := LineEdit.new()
	var preset: Variant = field.get("default", "")
	# JSON has one kind of number; Godot reads each as a float.
	edit.text = str(int(preset)) if field.get("type") == "integer" and preset is float else str(preset)
	_body.add_child(edit)
	return func() -> Variant:
		var text := edit.text.strip_edges()
		if field.get("type") == "integer" and text.is_valid_int():
			return text.to_int()
		if field.get("type") == "number" and text.is_valid_float():
			return text.to_float()
		if text == "" or field.get("type") != "string":
			if is_required:
				edit.grab_focus()
			return null
		return text


# ----------------------------------------------------------------

func _read_all() -> Dictionary:
	var values := {}
	for name in _readers:
		var value: Variant = _readers[name].call()
		if value != null:
			values[name] = value
	return values


func _add_text(text: String, color := "") -> void:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if color:
		label.add_theme_color_override("font_color", get_theme_color(color, "Editor"))
	_body.add_child(label)


func _use_code_font(label: RichTextLabel) -> void:
	label.add_theme_font_override("mono_font", get_theme_font("source", "EditorFonts"))


func _add_row() -> HFlowContainer:
	var row := HFlowContainer.new()
	_box.add_child(row)
	return row


func _add_button(row: Container, text: String, on_pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(on_pressed)
	row.add_child(button)
	button.disabled = true
	get_tree().create_timer(GUARD_SECONDS).timeout.connect(func() -> void:
		if is_instance_valid(button):
			button.disabled = false)
	return button
