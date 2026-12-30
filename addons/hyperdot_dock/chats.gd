@tool
extends RefCounted
## The earlier chats about this project, from the files Claude Code keeps. Their format is its own and can change: what
## cannot be read is left out, and a chat can be continued without being shown.

const ProgramLocator := preload("program_locator.gd")
const MAX_LISTED := 15
const MAX_BYTES := 4_000_000
const PIECE := 65536


## `{id, title, time}` of the newest chats, newest first.
static func list() -> Array[Dictionary]:
	var chats: Array[Dictionary] = []
	for file in DirAccess.get_files_at(_folder()):
		if file.get_extension() == "jsonl":
			chats.append({"id": file.get_basename(), "time": FileAccess.get_modified_time(_folder().path_join(file))})
	chats.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.time > b.time)
	var titled: Array[Dictionary] = []
	for chat in chats:
		chat["title"] = _title(chat.id)
		if chat.title:
			titled.append(chat)
		if titled.size() == MAX_LISTED:
			break
	return titled


## The messages of a chat as Claude Code sent them, without those meant for Claude only.
static func read(id: String) -> Array[Dictionary]:
	var messages: Array[Dictionary] = []
	for line in _read_end(id, MAX_BYTES).split("\n", false):
		if not (line.contains('"type":"user"') or line.contains('"type":"assistant"')):
			continue
		var message := _parse(line)
		if message.get("type") in ["user", "assistant"] and not (message.get("isMeta", false) or message.get("isSidechain", false) or message.get("isCompactSummary", false)):
			messages.append(message)
	return messages


## Whether `read` leaves out the beginning of a chat.
static func is_cut(id: String) -> bool:
	var file := FileAccess.open(_folder().path_join(id + ".jsonl"), FileAccess.READ)
	return file != null and file.get_length() > MAX_BYTES


## What the user typed, without what the dock and Claude Code added; empty when they typed nothing.
static func typed_text(content: Variant) -> String:
	var text := ""
	if content is String:
		text = content
	elif content is Array:
		for part: Variant in content:
			if part is Dictionary and part.get("type") == "text":
				text += str(part.get("text", ""))
	var command := RegEx.create_from_string("(?s)<command-name>(.*?)</command-name>.*?<command-args>(.*?)</command-args>").search(text)
	if command:
		text = "%s %s" % [command.get_string(1), command.get_string(2)]
	text = text.get_slice("<godot_editor_context>", 0).get_slice("\n\nAttached files:\n", 0).strip_edges()
	return "" if text.begins_with("<") or text.begins_with("[Request interrupted") else text


static func _folder() -> String:
	var project := ProjectSettings.globalize_path("res://").trim_suffix("/")
	return ProgramLocator.claude_folder().path_join("projects").path_join(RegEx.create_from_string("[^a-zA-Z0-9]").sub(project, "-", true))


static func _title(id: String) -> String:
	for key in ["customTitle", "aiTitle"]:
		var found := RegEx.create_from_string('"%s":("(?:[^"\\\\]|\\\\.)*")' % key).search_all(_read_end(id, PIECE))
		if found:
			return str(JSON.parse_string(found[-1].get_string(1)))
	var file := FileAccess.open(_folder().path_join(id + ".jsonl"), FileAccess.READ)
	while file and file.get_position() < PIECE * 4 and not file.eof_reached():
		var message := _parse(file.get_line())
		if message.get("type") == "user" and not message.get("isMeta", false):
			var text := typed_text(message.get("message", {}).get("content"))
			if text:
				return text.get_slice("\n", 0)
	return ""


static func _read_end(id: String, bytes: int) -> String:
	var file := FileAccess.open(_folder().path_join(id + ".jsonl"), FileAccess.READ)
	if file == null:
		return ""
	if file.get_length() > bytes:
		file.seek(file.get_length() - bytes)
		file.get_line()
	return file.get_buffer(file.get_length() - file.get_position()).get_string_from_utf8()


static func _parse(line: String) -> Dictionary:
	var json := JSON.new()
	return json.data if json.parse(line) == OK and json.data is Dictionary else {}
