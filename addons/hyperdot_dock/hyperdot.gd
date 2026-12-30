@tool
extends Node
## Hyperdot as the dock uses it: finds the kit, asks it for its commands, skills and last test result, and runs the tests.

signal offers_changed
signal status_changed
## The kit has new files: Claude must load them again.
signal kit_changed
## What came of an update, for the user.
signal updated(text: String, is_problem: bool)

const PipeProcess := preload("pipe_process.gd")
const ProgramLocator := preload("program_locator.gd")
const Updater := preload("updater.gd")
const SCRIPT := "ci/godot/hyperdot.ps1"
const HISTORY := "res://.godot/hyperdot-history.jsonl"
## What the kit offers is read from here.
const HELP := "docs/help.md"
## The form of the kit's answers that this dock reads.
const SCHEMA := "hyperdot/1"
const SUMMARY := "res://test-results/summary.json"

## Full paths; empty when not found.
var pwsh := ""
var script_path := ""
## `{name, kind, summary}` for each command and skill, in Hyperdot's order.
var offers: Array[Dictionary] = []
## The last test run as `status` reports it; empty before the first.
var last_run := {}
## Files changed since the last run of every test, the first ten.
var changed_files: Array = []
## Nothing has changed since then, for certain.
var is_current := false
## Each failure of the last run: `{name, message, file, line}`.
var failures: Array[Dictionary] = []
## What the test run is doing now; empty when none runs.
var step := ""
## Why there is no result, for the user.
var problem := ""

## The version of the dock that came with Hyperdot, when it is newer than this one.
var new_dock := ""
var updater := Updater.new()

var _tests := PipeProcess.new()
var _tests_output := PackedStringArray()
var _was_stopped := false
var _questions: Array[PipeProcess] = []
var _is_asking_status := false
var _is_status_wanted := false
var _history_time := 0
var _help_time := 0


func _ready() -> void:
	_tests.line_received.connect(_on_test_line)
	_tests.exited.connect(_on_tests_exited)
	add_child(updater)
	updater.finished.connect(_on_update_finished)
	var timer := Timer.new()
	timer.wait_time = 2.0
	timer.timeout.connect(_check_files)
	add_child(timer)
	timer.start()


func _process(_delta: float) -> void:
	_tests.poll()
	for question: PipeProcess in _questions.duplicate():
		question.poll()


func shutdown() -> void:
	_tests.shutdown()
	updater.shutdown()
	for question in _questions:
		question.shutdown()
	_questions.clear()


func connect_to(pwsh_path: String, custom_script: String) -> void:
	pwsh = pwsh_path
	script_path = custom_script.replace("\\", "/") if custom_script else _find_script()
	if script_path == "":
		problem = "Hyperdot was not found: not in this project, not above it, not as a Claude Code plugin. Set Editor Settings > Hyperdot Dock > Hyperdot Path."
	elif pwsh == "":
		problem = "PowerShell 7 (pwsh) was not found. Install it, or set Editor Settings > Hyperdot Dock > Pwsh Path."
	status_changed.emit()
	if problem:
		return
	_read_offers()
	refresh()


## Asks the kit what it offers. `on_done` gets the names that are new and those that are gone.
func _read_offers(on_done := Callable()) -> void:
	_help_time = _time_of_help()
	new_dock = Updater.newer_dock(kit_folder())
	_ask(["help"], func(answer: Dictionary) -> void:
		var before := offers.map(_name_offer)
		offers.clear()
		for entry in answer.get("entries", []):
			if entry.get("kind") in ["command", "skill"] and entry.get("name") != "help":
				offers.append(entry)
		if answer.is_empty():
			problem = "Hyperdot did not say what it offers."
		elif answer.get("schema") != SCHEMA:
			problem = "This Hyperdot answers in another form (%s) than this dock reads (%s). Update both." % [answer.get("schema"), SCHEMA]
		offers_changed.emit()
		status_changed.emit()
		if on_done.is_valid():
			var now := offers.map(_name_offer)
			on_done.call(now.filter(func(one: String) -> bool: return not before.has(one)), before.filter(func(one: String) -> bool: return not now.has(one))))


static func _name_offer(offer: Dictionary) -> String:
	return "%s %s" % [offer.kind, offer.name]


func _time_of_help() -> int:
	var path := kit_folder().path_join(HELP)
	return FileAccess.get_modified_time(path) if FileAccess.file_exists(path) else 0


## Updates the kit, then reads again what it offers.
func update(claude: String) -> void:
	if updater.is_running or step or script_path == "":
		return
	updater.start(kit_folder(), claude)
	status_changed.emit()


func _on_update_finished(reason: String, old: String, new: String) -> void:
	if reason:
		updated.emit("Hyperdot was not updated. " + reason, true)
		status_changed.emit()
		return
	problem = ""
	_read_offers(func(added: Array, gone: Array) -> void:
		var text := "Hyperdot is up to date (%s, %s)." % [_version(), new.left(7)]
		if old != new:
			text = "Hyperdot was updated from %s to %s (%s)." % [old.left(7), new.left(7), _version()]
			if added:
				text += " New: %s." % ", ".join(PackedStringArray(added))
			if gone:
				text += " Gone: %s." % ", ".join(PackedStringArray(gone))
			kit_changed.emit()
		if new_dock:
			text += " This dock has a new version too, %s: press Restart." % new_dock
		updated.emit(text, false))
	refresh()


## The kit's version: its newest heading in the changelog.
func _version() -> String:
	var file := FileAccess.open(kit_folder().path_join("CHANGELOG.md"), FileAccess.READ)
	var heading := RegEx.create_from_string("^## ([0-9]+\\.[0-9]+\\.[0-9]+\\S*) - ")
	while file and not file.eof_reached():
		var found := heading.search(file.get_line())
		if found:
			return found.get_string(1)
	return "no version"


## The kit's own folder: the plugin Claude Code loads, when the kit is whole.
func kit_folder() -> String:
	return script_path.trim_suffix(SCRIPT).trim_suffix("/")


func is_plugin() -> bool:
	return script_path != "" and FileAccess.file_exists(kit_folder().path_join(".claude-plugin/plugin.json"))


## The words that make Claude use a command or skill, to put before what the user typed.
func prompt_for(offer: Dictionary) -> String:
	if offer.kind == "command":
		return "Run Hyperdot's %s command (pwsh -File \"%s\" %s -Json) " % [offer.name, script_path, offer.name]
	if is_plugin():
		return "/hyperdot:%s " % offer.name
	if FileAccess.file_exists("res://.claude/skills/%s/SKILL.md" % offer.name):
		return "/%s " % offer.name
	return "Read \"%s\" and follow it. " % kit_folder().path_join(".agents/skills/%s/SKILL.md" % offer.name)


## Asks Hyperdot again for the last result and what has changed since.
func refresh() -> void:
	if problem and script_path == "" or pwsh == "" or step:
		return
	if _is_asking_status:
		_is_status_wanted = true
		return
	_is_asking_status = true
	_history_time = FileAccess.get_modified_time(HISTORY) if FileAccess.file_exists(HISTORY) else 0
	_ask(["status"], _on_status)


func run_tests() -> void:
	if step or script_path == "" or pwsh == "":
		return
	problem = ""
	_was_stopped = false
	_tests_output.clear()
	if _tests.start(pwsh, _arguments(["test"])) != OK:
		problem = "Could not start %s." % pwsh
	else:
		step = "Starting"
	status_changed.emit()


func stop_tests() -> void:
	_was_stopped = true
	_tests.kill()


func _find_script() -> String:
	var folders := PackedStringArray()
	var folder := ProjectSettings.globalize_path("res://").trim_suffix("/")
	while folder != "" and not folders.has(folder):
		folders.append(folder)
		folder = folder.get_base_dir()
	folders.append(_installed_kit())
	for one in folders:
		if one and FileAccess.file_exists(one.path_join(SCRIPT)):
			return one.path_join(SCRIPT)
	return ""


## Where Claude Code keeps the Hyperdot plugin, when it is installed.
func _installed_kit() -> String:
	var known: Variant = _parse_file(ProgramLocator.claude_folder().path_join("plugins/known_marketplaces.json")).get("hyperdot")
	return str(known.get("installLocation", "")).replace("\\", "/") if known is Dictionary else ""


func _arguments(command: Array) -> PackedStringArray:
	var arguments := PackedStringArray(["-NoProfile", "-NonInteractive", "-File", script_path])
	arguments.append_array(command)
	arguments.append_array(["-Project", ProjectSettings.globalize_path("res://").trim_suffix("/"), "-Json"])
	return arguments


## Runs a read-only command beside the editor and hands over its JSON; an empty dictionary when there was none.
func _ask(command: Array, on_answer: Callable) -> void:
	var question := PipeProcess.new()
	var output := PackedStringArray()
	question.line_received.connect(func(text: String, is_error: bool) -> void:
		if not is_error:
			output.append(text))
	question.exited.connect(func() -> void:
		_questions.erase(question)
		on_answer.call(_parse_output(output)))
	if question.start(pwsh, _arguments(command)) == OK:
		_questions.append(question)
	else:
		on_answer.call({})


func _on_status(answer: Dictionary) -> void:
	_is_asking_status = false
	if answer.get("ok", false):
		last_run = _dictionary(_dictionary(answer.get("runs")).get("test"))
		var last_full := _dictionary(answer.get("lastFullTest"))
		changed_files = last_full.get("changedFiles", [])
		is_current = last_full.get("current") == true
		failures = _read_failures()
		status_changed.emit()
	if _is_status_wanted:
		_is_status_wanted = false
		refresh()


## The failed tests, with messages while summary.json is still this run's.
func _read_failures() -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	if last_run.get("ok", true):
		return found
	var started := Time.get_unix_time_from_datetime_string(str(last_run.get("started", "")).left(19))
	var written := FileAccess.get_modified_time(SUMMARY) if FileAccess.file_exists(SUMMARY) else 0
	var summary := _parse_file(SUMMARY) if written >= started - 1 else {}
	for runner in summary.get("runners", []):
		for one in runner.get("failures", []):
			found.append({"name": str(one.get("Name", "")), "message": str(one.get("Message", "")), "file": str(one.get("File", "")), "line": int(_number(one.get("Line")))})
		if not runner.get("ok", true) and runner.get("failures", []).is_empty():
			found.append({"name": str(runner.get("runner", "")), "message": "failed without naming a test", "file": "", "line": 0})
	if found.is_empty():
		for one in last_run.get("failures", []):
			found.append({"name": str(one).get_slice("|", 1), "message": "", "file": "", "line": 0})
	return found


## Notices a test run and a kit update made outside this dock.
func _check_files() -> void:
	if pwsh and script_path and not updater.is_running and _time_of_help() not in [0, _help_time]:
		_read_offers()
		kit_changed.emit()
	if FileAccess.file_exists(HISTORY) and FileAccess.get_modified_time(HISTORY) != _history_time:
		refresh()


func _on_test_line(text: String, is_error: bool) -> void:
	if not is_error:
		_tests_output.append(text)
	var line := RegEx.create_from_string("\\x1b\\[[0-9;]*m").sub(text, "", true).strip_edges()
	if line.begins_with("== ") and line.ends_with(" =="):
		step = line.trim_prefix("== ").trim_suffix(" ==")
	elif line.begins_with("[hyperdot] "):
		step = line.trim_prefix("[hyperdot] ")
	else:
		return
	status_changed.emit()


func _on_tests_exited() -> void:
	step = ""
	var answer := _parse_output(_tests_output)
	if _was_stopped:
		problem = "Stopped."
	elif answer.is_empty():
		problem = "The test run ended without a result."
	elif not answer.get("ok", false):
		# "2 of 13 tests failed" says no more than the list; a broken build or engine error does.
		var error := _dictionary(answer.get("error"))
		if error.get("code") != "tests-failed":
			problem = str(error.get("message", ""))
	status_changed.emit()
	refresh()


static func _parse_output(lines: PackedStringArray) -> Dictionary:
	var text := "\n".join(lines)
	return _parse(text.substr(maxi(0, text.find("{"))))


static func _parse_file(path: String) -> Dictionary:
	return _parse(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else {}


static func _parse(text: String) -> Dictionary:
	var json := JSON.new()
	return _dictionary(json.data) if json.parse(text) == OK else {}


static func _dictionary(value: Variant) -> Dictionary:
	return value if value is Dictionary else {}


static func _number(value: Variant) -> float:
	return value if value is float or value is int else 0.0
