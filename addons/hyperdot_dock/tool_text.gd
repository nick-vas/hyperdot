@tool
extends RefCounted
## What Claude's tools do, in words, and changes to files as coloured lines.

const Places := preload("places.gd")
const FOLD := 1000
const MAX_LINE := 20000

static var _invisible: RegEx


static func describe(tool: String, input: Dictionary) -> String:
	return plain(_describe(tool, input))


static func _describe(tool: String, input: Dictionary) -> String:
	if tool.begins_with("mcp__"):
		var arguments := PackedStringArray()
		for key in input:
			if key != "projectPath":
				arguments.append("%s=%s" % [key, _short(str(input[key]), 60)])
		return short_name(tool) + (" (%s)" % ", ".join(arguments) if arguments else "")
	match tool:
		"Bash", "PowerShell":
			return "run: " + _short(str(input.get("command", "")), 200)
		"Write":
			return "write " + Places.short(str(input.get("file_path", "")))
		"Edit", "MultiEdit", "NotebookEdit":
			return "edit " + Places.short(str(input.get("file_path", input.get("notebook_path", ""))))
		"Read":
			return "read " + Places.short(str(input.get("file_path", "")))
		"Glob", "Grep":
			return "search %s" % input.get("pattern", "")
		"WebFetch":
			return "read %s" % input.get("url", "")
		"WebSearch":
			return "search the web: %s" % input.get("query", "")
		"Agent", "Task":
			return "start a subagent: %s" % input.get("description", "")
		"Skill":
			return "use the skill %s" % input.get("skill", "")
		"TodoWrite", "TaskCreate", "TaskUpdate":
			return "update its task list"
		"AskUserQuestion":
			return "ask you"
		"EnterPlanMode":
			return "plan before it changes anything"
		"ExitPlanMode":
			return "carry out this plan"
	return "%s %s" % [tool, _short(JSON.stringify(input), 160)]


static func _short(text: String, most: int) -> String:
	return text if text.length() <= most else text.left(most) + "…"


static func short_name(tool: String) -> String:
	if not tool.begins_with("mcp__"):
		return tool
	var parts := tool.split("__")
	var server := parts[1].trim_prefix("plugin_").trim_suffix("_godot")
	return "%s: %s" % [server, "__".join(parts.slice(2))] if parts.size() > 2 else "every tool of " + server


## What the user should see before allowing a tool, as `{text, mark}` lines; `mark` is "+", "-" or "".
static func preview(tool: String, input: Dictionary) -> Array[Dictionary]:
	var lines: Array[Dictionary] = []
	# What the lines and `describe` show; the rest of the input is listed after it.
	var told := ["file_path"]
	match tool:
		"Edit":
			told.append_array(["old_string", "new_string", "replace_all"])
			lines.append_array(_marked(input.get("old_string", ""), "-"))
			lines.append_array(_marked(input.get("new_string", ""), "+"))
			if input.get("replace_all", false):
				lines.append({"text": "(everywhere in the file)", "mark": ""})
		"MultiEdit":
			told.append("edits")
			for edit: Dictionary in input.get("edits", []):
				lines.append_array(_marked(edit.get("old_string", ""), "-"))
				lines.append_array(_marked(edit.get("new_string", ""), "+"))
		"Write":
			told.append("content")
			lines = _marked(input.get("content", ""), "+")
		"Bash", "PowerShell":
			told = ["command"]
			lines = _marked(input.get("command", ""), "")
		_:
			# All of it, as `describe` shortens it and the user is asked to allow it.
			told = []
	for key in input:
		if key not in told:
			lines.append_array(_marked("%s: %s" % [key, input[key] if input[key] is String else JSON.stringify(input[key])], ""))
	return lines


## The lines of a finished edit, from the patch in its result.
static func patch_lines(patch: Array) -> Array[Dictionary]:
	var lines: Array[Dictionary] = []
	for hunk: Dictionary in patch:
		for line in hunk.get("lines", []):
			var mark := str(line).left(1)
			# "\ No newline at end of file" is no line of the file.
			if mark == "\\":
				continue
			lines.append({"text": str(line).substr(1), "mark": mark if mark in ["+", "-"] else ""})
	return lines


## The lines as BBCode, no more than `most` of them.
static func colored(lines: Array[Dictionary], most: int, plus: Color, minus: Color) -> String:
	var shown := PackedStringArray()
	for line in lines.slice(0, most):
		var text := "[code]%s %s[/code]" % [line.mark if line.mark else " ", plain(fold(str(line.text))).replace("[", "[lb]")]
		shown.append(text if line.mark == "" else "[color=#%s]%s[/color]" % [(plus if line.mark == "+" else minus).to_html(), text])
	if lines.size() > most:
		shown.append("   … %d more lines" % (lines.size() - most))
	return "\n".join(shown)


## The text with its very long lines broken: Godot takes many seconds to lay out a line of 100,000 letters, such as a mesh in a
## scene file. Of a line longer than `MAX_LINE` the rest is only counted.
static func fold(text: String) -> String:
	if text.length() <= FOLD:
		return text
	var lines := PackedStringArray()
	for line in text.split("\n"):
		var rest := line.length() - MAX_LINE
		for at in range(0, clampi(line.length(), 1, MAX_LINE), FOLD):
			lines.append(line.substr(at, FOLD))
		if rest > 0:
			lines.append("… %d more letters in this line" % rest)
	return "\n".join(lines)


## The text with its invisible characters as codes, such as <U+202E>: they can make a command look like another one, by turning
## the direction of the letters after them or by not showing at all.
static func plain(text: String) -> String:
	if _invisible == null:
		_invisible = RegEx.create_from_string("[\\x{01}-\\x{08}\\x{0b}-\\x{1f}\\x{7f}-\\x{9f}\\x{ad}\\x{61c}\\x{115f}\\x{1160}\\x{180e}\\x{200b}-\\x{200f}\\x{2028}-\\x{202e}\\x{2060}-\\x{206f}\\x{3164}\\x{feff}\\x{ffa0}\\x{e0000}-\\x{e007f}]")
	text = text.replace("\r\n", "\n")
	var shown := ""
	var from := 0
	for found in _invisible.search_all(text):
		shown += text.substr(from, found.get_start() - from) + "<U+%04X>" % found.get_string().unicode_at(0)
		from = found.get_end()
	return shown + text.substr(from)


static func result_text(content: Variant) -> String:
	if not content is Array:
		return str(content)
	var texts := PackedStringArray()
	for part: Variant in content:
		if part is Dictionary and part.get("type") == "text":
			texts.append(str(part.get("text", "")))
	return " ".join(texts)


static func _marked(text: String, mark: String) -> Array[Dictionary]:
	var lines: Array[Dictionary] = []
	for line in text.replace("\r\n", "\n").split("\n"):
		lines.append({"text": line, "mark": mark})
	return lines
