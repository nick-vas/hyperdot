extends SceneTree
## Runs one check of a chain (benchmark/Drift.ps1) inside a copy of the game and writes what it found to the file named by
## HYPERDOT_DRIFT_OUT: {"why": ""} when the check holds, the reason when it does not. Nothing is written when the check itself
## stopped at a script error (a method the game no longer has): it then returns "" or null, never HOLDS. The runner also
## reads Godot's errors for those of a helper, after which a check goes on with a value that means nothing.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var script: GDScript = load("res://drift_checks/%s.gd" % OS.get_environment("HYPERDOT_DRIFT_CHECK"))
	if script == null or not script.can_instantiate():
		# It names a class the game no longer has.
		quit()
		return
	var check: RefCounted = script.new()
	check.tree = self
	var why: Variant = await check.check()
	if typeof(why) == TYPE_STRING and why != "":
		var file := FileAccess.open(OS.get_environment("HYPERDOT_DRIFT_OUT"), FileAccess.WRITE)
		file.store_string(JSON.stringify({"why": "" if why == check.HOLDS else why}))
		file.close()
	quit()
