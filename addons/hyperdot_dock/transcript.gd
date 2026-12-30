@tool
extends RichTextLabel
## The conversation as the user sees it. Keeps what was shown, so that it can go back to an earlier message.

## The user clicked "undo" at one of their messages.
signal undo_clicked(message_id: String)
signal picture_clicked(block: Dictionary)

const Markdown := preload("markdown.gd")
const Pictures := preload("pictures.gd")
const Places := preload("places.gd")
const ToolText := preload("tool_text.gd")

## Each thing shown: the name of the method that draws it, then its arguments.
var _entries: Array[Array] = []
## What the links stand for, by the number in their `url`.
var _targets: Array = []
var _reply: Markdown
var _reply_text := ""
var _unshown := ""
## Claude spoke last, so that its name is not repeated.
var _is_claude_speaking := false


func _init() -> void:
	bbcode_enabled = true
	scroll_following = true
	selection_enabled = true
	context_menu_enabled = true
	focus_mode = Control.FOCUS_CLICK
	meta_clicked.connect(_on_meta_clicked)
	# The words of a link can differ from where it leads.
	meta_hover_started.connect(func(meta: Variant) -> void:
		var target: Dictionary = _targets[str(meta).to_int()]
		tooltip_text = str(target.get("page", target.get("path", ""))))
	meta_hover_ended.connect(func(_meta: Variant) -> void: tooltip_text = "")


func _ready() -> void:
	add_theme_font_override("mono_font", get_theme_font("source", "EditorFonts"))


func reset() -> void:
	_entries.clear()
	_clear()


func add_note(text: String, color := "font_disabled_color") -> void:
	_add(["_draw_note", text, color])


func add_user(text: String, id: String) -> void:
	_add(["_draw_user", text, id])


func add_picture(block: Dictionary, caption: String) -> void:
	_add(["_draw_picture", block, caption])


## What Claude says while it works.
func add_progress(text: String) -> void:
	_add(["_draw_progress", text])


func add_tool(tool: String, input: Dictionary, is_nested: bool) -> void:
	_add(["_draw_tool", tool, input, is_nested])


func add_lines(lines: Array[Dictionary], most: int) -> void:
	_add(["_draw_lines", lines, most])


func add_markdown(text: String) -> void:
	_add(["_draw_markdown", text])


## Shows more of the reply that is coming in, whole lines at a time.
func stream(text: String) -> void:
	if _reply == null:
		_reply = _start_reply()
		_reply_text = ""
		_unshown = ""
	_reply_text += text
	_unshown += text
	var end := _unshown.rfind("\n")
	if end >= 0:
		for line in ToolText.fold(_unshown.left(end)).split("\n"):
			append_text(_reply.line(line))
		_unshown = _unshown.substr(end + 1)


func end_stream() -> void:
	if _reply == null:
		return
	for line in ToolText.fold(_unshown).split("\n"):
		append_text(_reply.line(line))
	append_text(_reply.finish())
	_entries.append(["_draw_markdown", _reply_text])
	_reply = null


## Forgets the user's message with this id and all after it.
func go_back(id: String) -> void:
	end_stream()
	for index in _entries.size():
		if _entries[index][0] == "_draw_user" and _entries[index][2] == id:
			_entries.resize(index)
			break
	_clear()
	for entry in _entries:
		callv(entry[0], entry.slice(1))


func color(name: String) -> Color:
	return get_theme_color(name, "Editor")


func _clear() -> void:
	clear()
	_targets.clear()
	_reply = null
	_is_claude_speaking = false


func _add(entry: Array) -> void:
	end_stream()
	_entries.append(entry)
	callv(entry[0], entry.slice(1))


func _draw_note(text: String, color_name: String) -> void:
	append_text("[color=#%s]%s[/color]\n" % [color(color_name).to_html(), Markdown.escape(ToolText.fold(text))])


func _draw_user(text: String, id: String) -> void:
	_is_claude_speaking = false
	var undo := "   [url=%s][color=#%s]undo…[/color][/url]" % [_target({"undo": id}), color("font_disabled_color").to_html()] if id else ""
	append_text("\n[b]You[/b]%s\n%s\n" % [undo, Markdown.escape(ToolText.fold(text))])


func _draw_picture(block: Dictionary, caption: String) -> void:
	var image := Pictures.image_from_block(block)
	if image == null:
		_draw_note("(a picture the dock cannot show%s)" % (": " + caption if caption else ""), "font_disabled_color")
		return
	var ui_scale := EditorInterface.get_editor_scale()
	push_meta(_target({"picture": block}), RichTextLabel.META_UNDERLINE_NEVER)
	add_image(Pictures.thumbnail(image, clampi(int(size.x) - 32, 64, int(420 * ui_scale)), int(320 * ui_scale)))
	pop()
	newline()
	if caption:
		_draw_note(caption, "font_disabled_color")


func _draw_progress(text: String) -> void:
	append_text("[i]%s[/i]\n" % Markdown.escape(text))


func _draw_tool(tool: String, input: Dictionary, is_nested: bool) -> void:
	var text := Markdown.escape(ToolText.describe(tool, input))
	var place := Places.find(str(input.get("file_path", "")))
	if place:
		text = "[url=%s]%s[/url]" % [_target(place), text]
	append_text("[color=#%s]%s %s[/color]\n" % [color("font_disabled_color").to_html(), "    ↳" if is_nested else "  →", text])


func _draw_lines(lines: Array[Dictionary], most: int) -> void:
	append_text(ToolText.colored(lines, most, color("success_color"), color("error_color")) + "\n")


func _draw_markdown(text: String) -> void:
	var reply := _start_reply()
	for line in ToolText.fold(text).split("\n"):
		append_text(reply.line(line))
	append_text(reply.finish())


func _start_reply() -> Markdown:
	append_text("\n" if _is_claude_speaking else "\n[b][color=#%s]Claude[/color][/b]\n" % color("accent_color").to_html())
	_is_claude_speaking = true
	return Markdown.new(_link, color("accent_color").lerp(color("font_color"), 0.5))


## The `url` for a link Claude wrote: a web page or a file there is.
func _link(target: String) -> String:
	if target.begins_with("https://") or target.begins_with("http://"):
		return _target({"page": target})
	var place := Places.find(target)
	return _target(place) if place else ""


func _target(target: Dictionary) -> String:
	_targets.append(target)
	return str(_targets.size() - 1)


func _on_meta_clicked(meta: Variant) -> void:
	var target: Dictionary = _targets[str(meta).to_int()]
	if target.has("undo"):
		undo_clicked.emit(target.undo)
	elif target.has("picture"):
		picture_clicked.emit(target.picture)
	elif target.has("page"):
		OS.shell_open(target.page)
	else:
		Places.open(target)
