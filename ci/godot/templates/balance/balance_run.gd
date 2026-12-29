# godot --headless --path . --script res://tools/balance/balance_run.gd -- [--config=res://balance.json] [--out=balance-report.json] [--games=5000] [--seed=7]
# Prints the report as the last line; exit code 0 inside the bands, 1 outside, 2 when nothing was measured.
extends SceneTree

const BalanceSim := preload("balance_sim.gd")


func _init() -> void:
	quit(2)      # a script error below ends _init; without this Godot would then run on for ever
	var options := {"config": "res://balance.json", "out": "", "games": "", "seed": ""}
	for arg in OS.get_cmdline_user_args():
		var parts := arg.trim_prefix("--").split("=", true, 1)
		if parts.size() != 2 or not options.has(parts[0]):
			_finish({"schema": BalanceSim.SCHEMA, "ok": false, "error": {"code": "invalid-arguments", "message": "unknown option '%s'" % arg}}, "")
			return
		options[parts[0]] = parts[1]
	var config: Variant = JSON.parse_string(FileAccess.get_file_as_string(options.config))
	if not config is Dictionary:
		_finish({"schema": BalanceSim.SCHEMA, "ok": false, "error": {"code": "invalid-balance", "message": "%s is missing or not a JSON object" % options.config}}, "")
		return
	if options.games != "":
		config.games = int(options.games) if options.games.is_valid_int() else options.games
		for scenario: Variant in config.scenarios if config.get("scenarios") is Array else []:
			if scenario is Dictionary:
				scenario.erase("games")
	if options.seed != "":
		config.seed = int(options.seed) if options.seed.is_valid_int() else options.seed
	_finish(BalanceSim.run(config), options.out)


func _finish(report: Dictionary, path: String) -> void:
	if path != "":
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null:
			report = {"schema": BalanceSim.SCHEMA, "ok": false, "error": {"code": "invalid-arguments", "message": "cannot write %s: %s" % [path, error_string(FileAccess.get_open_error())]}}
		else:
			file.store_string(JSON.stringify(report, "  ", false))
	print(JSON.stringify(report, "", false))
	quit(0 if report.ok else 2 if report.has("error") else 1)
