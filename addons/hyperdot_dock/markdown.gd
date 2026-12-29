@tool
extends RefCounted
## Turns the Markdown Claude writes into BBCode, a line at a time so that a reply can be shown while it comes in.

## Called with each link's target; returns the text to use as its `url`.
var _add_link: Callable
var _code_color: String
var _is_in_code := false
var _table: Array[PackedStringArray] = []
static var _inline := RegEx.create_from_string("`([^`]+)`|\\[([^\\]]+)\\]\\(([^)\\s]+)\\)|\\*\\*(.+?)\\*\\*|(?<![\\w*])\\*([^*\\s][^*]*)\\*(?![\\w*])|~~(.+?)~~|(https?://[^\\s)>\\]]*[^\\s)>\\].,;:!?])")
static var _numbered := RegEx.create_from_string("^(\\s*)(\\d+[.)]) (.*)")


func _init(add_link: Callable, code_color: Color) -> void:
	_add_link = add_link
	_code_color = code_color.to_html()


## The BBCode of one more line; empty while a table is still coming in.
func line(text: String) -> String:
	var bare := text.strip_edges()
	if bare.begins_with("```") or bare.begins_with("~~~"):
		_is_in_code = not _is_in_code
		return _end_table()
	if _is_in_code:
		return "[code][color=#%s]  %s[/color][/code]\n" % [_code_color, escape(text)]
	if bare.begins_with("|") and bare.ends_with("|") and bare.length() > 1:
		var cells := bare.trim_prefix("|").trim_suffix("|").split("|")
		if not "".join(cells).replace("-", "").replace(":", "").strip_edges().is_empty():
			_table.append(cells)
		return ""
	return _end_table() + _block(text, bare) + "\n"


## What is left at the end of the reply.
func finish() -> String:
	_is_in_code = false
	return _end_table()


static func escape(text: String) -> String:
	return text.replace("[", "[lb]")


func _block(text: String, bare: String) -> String:
	if bare in ["---", "***", "___"]:
		return "[color=#%s]────────[/color]" % _code_color
	if bare.begins_with("#"):
		var title := bare.lstrip("#")
		if title.begins_with(" "):
			return "[b]%s[/b]" % _spans(title.strip_edges())
	if bare.begins_with("> "):
		return "[color=#%s]▎[/color][i]%s[/i]" % [_code_color, _spans(bare.substr(2))]
	var depth := (text.length() - text.lstrip(" \t").length()) / 2
	if bare.begins_with("- ") or bare.begins_with("* "):
		var item := bare.substr(2)
		var mark := "•"
		if item.begins_with("[ ] "):
			mark = "☐"
		elif item.begins_with("[x] "):
			mark = "☑"
		return "  ".repeat(depth + 1) + mark + " " + _spans(item if mark == "•" else item.substr(4))
	var numbered := _numbered.search(text)
	if numbered:
		return "  ".repeat(depth + 1) + numbered.get_string(2) + " " + _spans(numbered.get_string(3))
	return _spans(text)


func _spans(text: String) -> String:
	var result := ""
	var from := 0
	for found in _inline.search_all(text):
		result += escape(text.substr(from, found.get_start() - from))
		from = found.get_end()
		if found.get_string(1):
			var code := "[code][color=#%s]%s[/color][/code]" % [_code_color, escape(found.get_string(1))]
			result += _link(found.get_string(1), code)
		elif found.get_string(2):
			result += _link(found.get_string(3), _spans(found.get_string(2)))
		elif found.get_string(4):
			result += "[b]%s[/b]" % _spans(found.get_string(4))
		elif found.get_string(5):
			result += "[i]%s[/i]" % _spans(found.get_string(5))
		elif found.get_string(6):
			result += "[s]%s[/s]" % _spans(found.get_string(6))
		else:
			result += _link(found.get_string(7), escape(found.get_string(7)))
	return result + escape(text.substr(from))


func _link(target: String, shown: String) -> String:
	var url: String = _add_link.call(target)
	return "[url=%s]%s[/url]" % [url, shown] if url else shown


func _end_table() -> String:
	if _table.is_empty():
		return ""
	var columns := _table[0].size()
	var result := "[table=%d]" % columns
	for row in _table.size():
		for column in columns:
			var cell := _spans(_table[row][column].strip_edges()) if column < _table[row].size() else ""
			result += "[cell padding=0,0,12,2]%s[/cell]" % ("[b]%s[/b]" % cell if row == 0 else cell)
	_table.clear()
	return result + "[/table]\n"
