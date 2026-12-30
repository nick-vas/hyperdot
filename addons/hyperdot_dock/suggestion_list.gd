@tool
extends ItemList
## Completes what is typed in the message box: "/" lists every command and skill, "@" the project's files.

## Asks for files whose name is like `text`; answer with `show_files`.
signal files_wanted(text: String)

const MAX_SHOWN := 60

## `{name, description, argumentHint}` for each slash command.
var commands: Array = []

var _box: TextEdit
var _dismissed := ""


func _init(box: TextEdit) -> void:
	_box = box
	visible = false
	focus_mode = Control.FOCUS_NONE
	custom_minimum_size.y = 170
	text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_box.text_changed.connect(_update)
	_box.caret_changed.connect(_update)
	item_clicked.connect(func(index: int, _position: Vector2, _button: int) -> void: _accept(index))


## Handles a key for the message box while the list is open; true when it was meant for the list.
func handle_key(event: InputEventKey) -> bool:
	if not visible:
		return false
	var selected := get_selected_items()[0]
	match event.keycode:
		KEY_DOWN, KEY_UP:
			var next := wrapi(selected + (1 if event.keycode == KEY_DOWN else -1), 0, item_count)
			select(next)
			ensure_current_is_visible()
		KEY_TAB:
			_accept(selected)
		KEY_ENTER, KEY_KP_ENTER:
			if event.shift_pressed or get_item_metadata(selected) == _word():
				return false
			_accept(selected)
		KEY_ESCAPE:
			_dismissed = _word()
			visible = false
		_:
			return false
	return true


func show_files(files: Array) -> void:
	if not _word().begins_with("@"):
		return
	clear()
	for file: Dictionary in files.slice(0, MAX_SHOWN):
		var path := str(file.get("path", ""))
		_offer("@" + path, path, "")
	_open()


func _update() -> void:
	var word := _word()
	if word == _dismissed and word:
		return
	_dismissed = ""
	if word.begins_with("/") and _box.text.begins_with(word) and _box.get_caret_line() == 0:
		_show_commands(word.substr(1).to_lower())
	elif word.begins_with("@"):
		files_wanted.emit(word.substr(1))
	else:
		visible = false


func _show_commands(typed: String) -> void:
	clear()
	var starts := []
	var others := []
	for command: Dictionary in commands:
		var name := str(command.get("name", ""))
		if name.begins_with("__"):
			continue
		if name.begins_with(typed) or name.get_slice(":", 1).begins_with(typed):
			starts.append(command)
		elif name.contains(typed):
			others.append(command)
	for command: Dictionary in (starts + others).slice(0, MAX_SHOWN):
		var hint := str(command.get("argumentHint", ""))
		var summary := str(command.get("description", "")).get_slice("\n", 0)
		# "(Hyperdot) Use when…": the name says the plugin already.
		if summary.begins_with("(") and str(command.name).contains(":"):
			summary = summary.substr(summary.find(") ") + 2)
		_offer("/" + command.name, "/%s%s: %s" % [command.name, " " + hint if hint else "", summary], summary)
	_open()


func _offer(insert: String, shown: String, tooltip: String) -> void:
	var index := add_item(shown)
	set_item_metadata(index, insert)
	set_item_tooltip(index, tooltip)


func _open() -> void:
	visible = item_count > 0
	if visible:
		select(0)


func _accept(index: int) -> void:
	var insert: String = get_item_metadata(index)
	var line := _box.get_caret_line()
	var end := _box.get_caret_column()
	var start := end - _word().length()
	_dismissed = insert
	_box.set_line(line, _box.get_line(line).left(start) + insert + " " + _box.get_line(line).substr(end))
	_box.set_caret_column(start + insert.length() + 1)
	visible = false
	_box.grab_focus()


## The word before the caret.
func _word() -> String:
	var before := _box.get_line(_box.get_caret_line()).left(_box.get_caret_column())
	return before.get_slice(" ", before.get_slice_count(" ") - 1)
