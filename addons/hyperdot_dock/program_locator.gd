@tool
extends RefCounted
## Finds a command-line program. An editor started from an icon often has a shorter PATH than a terminal.


static func find_claude(custom_path: String) -> String:
	var extra := PackedStringArray()
	if OS.get_name() == "Windows":
		extra.append(OS.get_environment("USERPROFILE").path_join(".local/bin/claude.exe"))
		# npm puts a .cmd shim on PATH, which cannot be piped to; the program sits beside it.
		extra.append(OS.get_environment("APPDATA").path_join("npm/node_modules/@anthropic-ai/claude-code/bin/claude.exe"))
	else:
		extra.append(OS.get_environment("HOME").path_join(".local/bin/claude"))
		extra.append(OS.get_environment("HOME").path_join(".claude/local/claude"))
	return _find("claude", custom_path, extra)


static func find_pwsh(custom_path: String) -> String:
	var extra := PackedStringArray()
	if OS.get_name() == "Windows":
		extra.append(OS.get_environment("ProgramFiles").path_join("PowerShell/7/pwsh.exe"))
		extra.append(OS.get_environment("LOCALAPPDATA").path_join("Microsoft/WindowsApps/pwsh.exe"))
	return _find("pwsh", custom_path, extra)


static func find_program(program: String) -> String:
	return _find(program, "", PackedStringArray())


static func _find(program: String, custom_path: String, extra: PackedStringArray) -> String:
	if custom_path != "":
		return custom_path if FileAccess.file_exists(custom_path) else ""
	var candidates := PackedStringArray()
	var output := []
	if OS.get_name() == "Windows":
		OS.execute("where.exe", [program + ".exe"], output)
	else:
		OS.execute("/bin/sh", ["-lc", "command -v " + program], output)
	for line in str(output[0] if output else "").split("\n", false):
		candidates.append(line.strip_edges())
	candidates.append_array(extra)
	if OS.get_name() != "Windows":
		for folder in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]:
			candidates.append(folder.path_join(program))
	for candidate in candidates:
		if FileAccess.file_exists(candidate):
			return candidate
	return ""


## Where Claude Code keeps its chats and plugins.
static func claude_folder() -> String:
	var folder := OS.get_environment("CLAUDE_CONFIG_DIR")
	return folder if folder else OS.get_environment("USERPROFILE" if OS.get_name() == "Windows" else "HOME").path_join(".claude")
