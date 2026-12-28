extends SceneTree
## Runs one check of a chain (benchmark/Drift.ps1) inside a copy of the game and writes what it found to the file named by
## HYPERDOT_DRIFT_OUT: {"why": ""} when the check holds, the reason when it does not. Nothing is written when the check itself
## broke (a script error, a method the game no longer has), which the runner tells apart from both.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var check: RefCounted = load("res://drift_checks/%s.gd" % OS.get_environment("HYPERDOT_DRIFT_CHECK")).new()
	check.tree = self
	var why: Variant = await check.check()
	if typeof(why) == TYPE_STRING:
		var file := FileAccess.open(OS.get_environment("HYPERDOT_DRIFT_OUT"), FileAccess.WRITE)
		file.store_string(JSON.stringify({"why": why}))
		file.close()
	quit()
