extends GutTest

const GOOD := "var api = {}\nfunc mod_init(granted):\n\tapi = granted\n\tapi[\"log\"].call(\"hello\")\n"

var said: Array[String] = []


func _api(id: String) -> Dictionary:
	return {"version": SandboxedMods.API_VERSION, "log": func(text: Variant) -> void: said.append("%s: %s" % [id, str(text).left(200)])}


func test_every_hostile_mod_is_refused() -> void:
	if not SandboxedMods.is_available():
		fail_test("godot-sandbox is not installed, or has no library for this platform")
		return
	assert_eq(HostileMods.run(self, _api), PackedStringArray())
	assert_false(FileAccess.file_exists("user://hostile.txt"))
	for error: GutTrackedError in get_errors():
		error.handled = true  # each refusal is an engine error


func test_a_mod_uses_only_the_api() -> void:
	if not SandboxedMods.is_available():
		fail_test("godot-sandbox is not installed, or has no library for this platform")
		return
	var mods := SandboxedMods.new()
	mods.api = _api
	mods.marker = "user://test_running"
	add_child_autofree(mods)
	mods.clear_crash()
	assert_not_null(mods.load_source("hello", GOOD))
	assert_eq(said, ["hello: hello"] as Array[String])


func test_an_attack_that_does_not_compile_is_named() -> void:
	if not SandboxedMods.is_available():
		fail_test("godot-sandbox is not installed, or has no library for this platform")
		return
	var through := HostileMods.run(self, _api, {"broken": "func attack(api):\n\tthis is not a script\n"})
	assert_eq(through.size(), 1)
	assert_string_starts_with(through[0], "broken: not tested")
	for error: GutTrackedError in get_errors():
		error.handled = true


func test_a_slow_mod_is_stopped_and_the_games_data_stays_writable() -> void:
	if not SandboxedMods.is_available():
		fail_test("godot-sandbox is not installed, or has no library for this platform")
		return
	var stats := {"hp": 10, "items": [1]}
	var mods := SandboxedMods.new()
	mods.marker = "user://test_running"
	mods.api = func(_id: String) -> Dictionary: return {"stats": stats}
	add_child_autofree(mods)
	mods.clear_crash()
	assert_not_null(mods.load_source("quick", HostileMods.HEAD + "func _process(_delta):\n\tvar i = 0\n"))
	assert_not_null(mods.load_source("slow", HostileMods.HEAD + "func _process(_delta):\n\tvar i = 0\n\twhile i < 3000000:\n\t\ti += 1\n"))
	assert_false(stats.is_read_only() or stats["items"].is_read_only())
	await wait_process_frames(60)
	assert_null(mods.get_mod("slow"))
	assert_not_null(mods.get_mod("quick"))


func test_mods_stay_off_after_a_crash() -> void:
	FileAccess.open("user://test_running", FileAccess.WRITE).close()
	var mods := SandboxedMods.new()
	mods.marker = "user://test_running"
	add_child_autofree(mods)
	assert_true(mods.started_safe)
	assert_eq(mods.load_all(), 0)
	assert_null(mods.load_source("hello", GOOD))
	mods.clear_crash()
	assert_false(mods.started_safe)


func test_a_mod_touches_only_what_the_game_allows() -> void:
	if not SandboxedMods.is_available():
		fail_test("godot-sandbox is not installed, or has no library for this platform")
		return
	var mods := SandboxedMods.new()
	mods.marker = "user://test_running"
	var label: Label = autofree(Label.new())
	mods.api = func(id: String) -> Dictionary: return {"label": func() -> Object:
		mods.get_mod(id).call("add_allowed_object", label)
		return label}
	mods.allow_property = func(_id: String, object: Object, property: String, _is_write: bool) -> bool:
		return object == label and property == "text"
	add_child_autofree(mods)
	mods.clear_crash()
	var source := "var api = {}\nfunc mod_init(granted):\n\tapi = granted\n%s"
	var mod := mods.load_source("text", source % "func go():\n\tapi[\"label\"].call().text = \"hi\"\n")
	mod.call("go")
	assert_eq(label.text, "hi")
	assert_eq(SandboxedMods.faults(mod), 0)
	mod = mods.load_source("name", source % "func go():\n\tapi[\"label\"].call().visible = false\n")
	mod.call("go")
	assert_true(label.visible)
	assert_gt(SandboxedMods.faults(mod), 0)
	mod = mods.load_source("method", source % "func go():\n\tapi[\"label\"].call().hide()\n")
	mod.call("go")
	assert_true(label.visible)
	assert_gt(SandboxedMods.faults(mod), 0)
	for error: GutTrackedError in get_errors():
		error.handled = true
