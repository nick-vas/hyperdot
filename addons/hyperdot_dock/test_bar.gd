@tool
extends VBoxContainer
## The last test result, what failed, and Run tests.

const Hyperdot := preload("hyperdot.gd")
const Places := preload("places.gd")
const Scenes := preload("scenes.gd")
const MAX_SHOWN := 8

signal update_clicked
signal restart_clicked

var _hyperdot: Hyperdot
var _headline: Label
var _run_button: Button
var _update_button: Button
var _details: RichTextLabel
## What the links in `_details` stand for, by number.
var _places := PackedStringArray()


func _init(hyperdot: Hyperdot) -> void:
	_hyperdot = hyperdot


func _ready() -> void:
	var row := HBoxContainer.new()
	add_child(row)
	_headline = Label.new()
	_headline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_headline.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_headline.mouse_filter = Control.MOUSE_FILTER_STOP
	row.add_child(_headline)
	_run_button = Button.new()
	_run_button.pressed.connect(_on_button_pressed)
	row.add_child(_run_button)
	_update_button = Button.new()
	_update_button.pressed.connect(func() -> void: (restart_clicked if _hyperdot.new_dock else update_clicked).emit())
	row.add_child(_update_button)

	_details = RichTextLabel.new()
	_details.bbcode_enabled = true
	_details.fit_content = true
	_details.selection_enabled = true
	_details.meta_clicked.connect(_open)
	add_child(_details)

	var timer := Timer.new()
	timer.wait_time = 30.0
	timer.timeout.connect(_update)
	add_child(timer)
	timer.start()
	_hyperdot.status_changed.connect(_update)
	_update()


func _update() -> void:
	var is_running := _hyperdot.step != ""
	_run_button.text = "Stop" if is_running else "Run tests"
	_run_button.disabled = _hyperdot.script_path == "" or _hyperdot.pwsh == ""
	_run_button.disabled = _run_button.disabled or _hyperdot.updater.is_running
	_update_button.disabled = is_running or _hyperdot.updater.is_running or _hyperdot.script_path == ""
	_update_button.text = "Restart" if _hyperdot.new_dock else ""
	_update_button.icon = null if _hyperdot.new_dock else get_theme_icon("Reload", "EditorIcons")
	_update_button.tooltip_text = "Put in version %s of this dock, which came with Hyperdot, and restart Godot" % _hyperdot.new_dock if _hyperdot.new_dock else "Update Hyperdot, and this dock with it"
	var said := _say()
	_headline.text = said[0]
	_headline.tooltip_text = said[0]
	_headline.add_theme_color_override("font_color", get_theme_color(said[1], "Editor"))

	var lines := PackedStringArray()
	_places.clear()
	if _hyperdot.problem:
		lines.append(_escape(_hyperdot.problem))
	if not is_running:
		for failure in _hyperdot.failures.slice(0, MAX_SHOWN):
			lines.append(_describe(failure))
		if _hyperdot.failures.size() > MAX_SHOWN:
			lines.append("and %d more" % (_hyperdot.failures.size() - MAX_SHOWN))
	_details.text = "\n".join(lines)
	_details.visible = not lines.is_empty()


## The headline and the editor colour it is drawn in.
func _say() -> Array[String]:
	var run := _hyperdot.last_run
	if _hyperdot.updater.is_running:
		return ["Updating Hyperdot…", "accent_color"]
	if _hyperdot.step:
		return ["Testing: " + _hyperdot.step, "accent_color"]
	if run.is_empty():
		return ["No test run yet", "font_disabled_color"]
	var age := _age(str(run.get("time", "")))
	if not run.get("ok", false):
		var code := str(run.get("code", ""))
		var count := maxi(run.get("failures", []).size(), run.get("failedRunners", []).size())
		if code not in ["", "tests-failed"]:
			return ["Tests failed (%s) · %s" % [code, age], "error_color"]
		return ["%d failed · %s" % [count, age], "error_color"]
	if not Hyperdot._dictionary(run.get("scope")).get("full", false):
		return ["Passed, but only some tests ran · " + age, "warning_color"]
	var changed := _hyperdot.changed_files.size()
	if changed:
		# Hyperdot names no more than ten.
		return ["All tests passed · %s · %s file%s changed since" % [age, "10 or more" if changed >= 10 else str(changed), "" if changed == 1 else "s"], "warning_color"]
	if not _hyperdot.is_current:
		return ["All tests passed · %s · what changed since is not known" % age, "warning_color"]
	return ["All tests passed · " + age, "success_color"]


func _describe(failure: Dictionary) -> String:
	var where := ""
	if failure.file:
		var place := "%s:%d" % [failure.file, failure.line]
		where = "  [url=%s]%s[/url]" % [_places.size(), _escape(str(failure.file).get_file()) + ":" + str(failure.line)]
		_places.append(place)
	var message := str(failure.message).strip_edges().get_slice("\n", 0).left(200)
	return "[color=#%s]✗[/color] %s%s%s" % [get_theme_color("error_color", "Editor").to_html(false), _escape(failure.name), where, "\n    " + _escape(message) if message else ""]


func _on_button_pressed() -> void:
	if _hyperdot.step:
		_hyperdot.stop_tests()
		return
	# On Windows a running C# game holds the files open that a build writes.
	if EditorInterface.is_playing_scene() and Array(DirAccess.get_files_at("res://")).any(func(file: String) -> bool: return file.ends_with(".csproj")):
		_hyperdot.problem = "Stop the game first: it uses the C# files that the tests build."
		_update()
		return
	Scenes.refresh()
	var both := Scenes.save()
	if both:
		_hyperdot.problem = "Changed by you and on disk: %s. Choose in Godot's question first." % ", ".join(both)
		_update()
		return
	_hyperdot.run_tests()


func _open(index: Variant) -> void:
	var found := Places.find(_places[str(index).to_int()])
	if found:
		Places.open(found)


static func _escape(text: String) -> String:
	return text.replace("[", "[lb]")


static func _age(time: String) -> String:
	var minutes := int(Time.get_unix_time_from_system() - Time.get_unix_time_from_datetime_string(time.left(19))) / 60
	if minutes < 1:
		return "just now"
	if minutes < 60:
		return "%d min ago" % minutes
	if minutes < 60 * 24:
		return "%d h ago" % (minutes / 60)
	return "%d days ago" % (minutes / 60 / 24)
