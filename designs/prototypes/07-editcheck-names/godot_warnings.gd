# Godot's own GDScript warnings, headless: the editor shows them, a headless run does not print them. Raised to errors in memory, they reach a Logger.
extends SceneTree
const PRE := "debug/gdscript/warnings/"


class Collector extends Logger:
	var lines: Array[Array] = []
	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _editor: bool, _type: int, _traces: Array[ScriptBacktrace]) -> void:
		lines.append([file, line, rationale if rationale != "" else code])
	func _log_message(_message: String, _error: bool) -> void:
		pass


func _initialize() -> void:
	var log := Collector.new()
	var on: Array[String] = []
	for p: Dictionary in ProjectSettings.get_property_list():
		var n: String = p["name"]
		if n.begins_with(PRE) and typeof(ProjectSettings.get_setting(n)) == TYPE_INT and p["hint_string"] == "Ignore,Warn,Error":
			if ProjectSettings.get_setting(n) == 1:
				on.append(n)
				ProjectSettings.set_setting(n, 0)
	var t := Time.get_ticks_msec()
	var files := OS.get_cmdline_user_args()
	for path in files:
		load(path)
	var t1 := Time.get_ticks_msec()
	OS.add_logger(log)
	for n in on: ProjectSettings.set_setting(n, 2)
	ProjectSettings.settings_changed.emit()
	var hits := {}
	for path in files:
		log.lines.clear()
		var _s := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
		for l: Array in log.lines:
			if l[0] == path and (l[2] as String).contains("Warning treated as error"):
				if not hits.has(path): hits[path] = {}
				hits[path]["%d|%s" % [l[1], (l[2] as String).replace("Parse Error: ", "").replace(" (Warning treated as error.)", "")]] = "?"
	var t2 := Time.get_ticks_msec()
	for n in on: ProjectSettings.set_setting(n, 0)
	for n in on:
		ProjectSettings.set_setting(n, 2)
		ProjectSettings.settings_changed.emit()
		for path: String in hits:
			log.lines.clear()
			var _s := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
			for l: Array in log.lines:
				var k := "%d|%s" % [l[1], (l[2] as String).replace("Parse Error: ", "").replace(" (Warning treated as error.)", "")]
				if l[0] == path and hits[path].has(k): hits[path][k] = n.trim_prefix(PRE)
		ProjectSettings.set_setting(n, 0)
	for path: String in hits:
		for k: String in hits[path]:
			print("@@lint %s|%s|%s" % [hits[path][k], path, k])
	print("@@done warnings on %d, first load %d ms, warnings %d ms, names %d ms" % [on.size(), t1 - t, t2 - t1, Time.get_ticks_msec() - t2])
	quit(0)
