# Plays a game's rules many times with bots, without a scene, and says how often they win, how long it takes and whether
# that is inside the band the design asks for. Copy this folder to res://tools/balance and write the game's rules beside it:
#
#   extends "res://tools/balance/balance_rules.gd"
#   func start(settings: Dictionary, luck: Luck) -> Variant: return {"hp": 30, "enemy": settings.get("enemy_hp", 20)}
#   func actions(state: Variant) -> Array: return ["attack", "heal"]
#   func act(state: Variant, action: Variant, luck: Luck) -> void: ...
#   func result(state: Variant) -> String: return "win" if state.enemy <= 0 else "lose" if state.hp <= 0 else ""
#   func bot(name: String) -> Callable: return smart      # func smart(state, actions, luck) -> action
#
# The rules should be the game's own code (the plain class the scene calls too), not a second copy of it.
# Every random draw goes through `luck`; the rules and the bots have a stream each, both made from the seed and the
# game's number, so game 17 has the same luck before and after a change, and with another bot.
extends RefCounted

const Luck := preload("luck.gd")
const Rules := preload("balance_rules.gd")
const SCHEMA := "hyperdot-balance/1"
## 95%: how wide the win rate's interval is.
const Z := 1.959964
## The largest whole number that a JSON number holds exactly in both languages.
const MOST := 1 << 53


# The first error in the rules or a bot, push_error() too. Godot goes on after one, so its games would be counted as if they meant something.
class Errors extends Logger:
	var first := ""

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _notify: bool, type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if type in [ERROR_TYPE_SCRIPT, ERROR_TYPE_ERROR] and first == "":
			first = "%s (%s:%d)" % [rationale if rationale != "" else code, file, line]


## Runs every scenario of a balance.json and returns its report (docs/balance.md). `rules` null: the script at config.rules.
static func run(config: Dictionary, rules: Rules = null) -> Dictionary:
	var problems := check_config(config)
	if not problems.is_empty():
		return {"schema": SCHEMA, "ok": false, "error": {"code": "invalid-balance", "message": "; ".join(problems)}}
	if rules == null:
		var path := _text(config, "rules")
		var script: Variant = load(path) if ResourceLoader.exists(path) else null
		if not (script is GDScript and script.can_instantiate()):
			return {"schema": SCHEMA, "ok": false, "error": {"code": "balance-no-rules", "message": "'%s' is not a script that loads" % path}}
		var made: Variant = script.new()
		if not made is Rules:
			return {"schema": SCHEMA, "ok": false, "error": {"code": "balance-no-rules", "message": "%s does not extend balance_rules.gd" % path}}
		rules = made
	var seed_value := int(config.get("seed", 1))
	var scenarios: Array[Dictionary] = []
	var errors := Errors.new()
	OS.add_logger(errors)
	for scenario: Dictionary in config.scenarios:
		scenarios.append(play(rules, scenario, seed_value, int(scenario.get("games", config.get("games", 1000))), int(config.get("maxTurns", 500)), errors))
		if errors.first != "":
			break
	OS.remove_logger(errors)
	if errors.first != "":
		return {"schema": SCHEMA, "ok": false, "error": {"code": "balance-rules-failed", "message": "%s: %s" % [config.scenarios[scenarios.size() - 1].name, errors.first]}}
	var groups := _groups(config, scenarios)
	var failed: Array[String] = []
	var unclear: Array[String] = []
	for item: Dictionary in scenarios + groups:
		for check: Dictionary in item.checks:
			if check.verdict != "inside":
				(failed if check.verdict == "outside" else unclear).append("%s: %s" % [item.name, check.message])
	return {"schema": SCHEMA, "ok": failed.is_empty(), "seed": seed_value, "scenarios": scenarios, "groups": groups, "failed": failed, "unclear": unclear}


static func play(rules: Rules, scenario: Dictionary, seed_value: int, games: int, max_turns: int, errors := Errors.new()) -> Dictionary:
	var choose := rules.bot(scenario.bot)
	var values := {"turns": PackedFloat64Array()}
	var results := {}
	for game in games:
		if errors.first != "":
			return {}
		var luck := Luck.new(Luck.mix(seed_value, game * 2))
		var bot_luck := Luck.new(Luck.mix(seed_value, game * 2 + 1))
		var state: Variant = rules.start(scenario.get("set", {}), luck)
		var turns := 0
		var result := rules.result(state)
		while result == "" and turns < max_turns and errors.first == "":
			rules.act(state, choose.call(state, rules.actions(state), bot_luck), luck)
			turns += 1
			result = rules.result(state)
		if result == "":
			result = "unfinished"
		results[result] = results.get(result, 0) + 1
		values.turns.append(turns)
		var metrics := rules.metrics(state)
		for key: String in metrics:
			if key == "turns":
				continue      # the simulation's own count
			if not values.has(key):
				values[key] = PackedFloat64Array()
			if not _number(metrics[key]):
				errors.first = "metrics() gave '%s' for '%s', not a finite number" % [metrics[key], key]
				return {}
			values[key].append(metrics[key])
	var wins: int = results.get("win", 0)
	var range95 := interval(wins, games)
	var stats := {}
	for key: String in values:
		stats[key] = _stats(values[key])
	var out := {"name": scenario.name, "bot": scenario.bot, "games": games, "results": results, "winRate": _round(float(wins) / games), "winRate95": [_round(range95[0]), _round(range95[1])], "stats": stats}
	out["checks"] = _checks(scenario.get("expect", {}), out, range95, float(results.get("unfinished", 0)) / games)
	return out


## Wilson's interval for a share of `total`: never outside 0 to 1, and honest near 0 and 1, where the plain one is not.
static func interval(count: int, total: int) -> Array[float]:
	var p := float(count) / total
	var z2 := Z * Z / total
	var middle := (p + z2 / 2) / (1 + z2)
	var half := Z * sqrt(p * (1 - p) / total + z2 / (4 * total)) / (1 + z2)
	return [maxf(0.0, middle - half), minf(1.0, middle + half)]


## What is wrong with a balance.json, so a misspelled key never becomes a check that did not run.
static func check_config(config: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for key: String in config:
		if key not in ["schema", "rules", "seed", "games", "maxTurns", "scenarios", "groups"]:
			out.append("unknown key '%s'" % key)
	if config.has("schema") and _text(config, "schema") != SCHEMA:
		out.append("'schema' is not %s" % SCHEMA)
	if not _whole(config.get("seed", 1), -MOST):
		out.append("'seed' needs a whole number")
	for key: String in ["games", "maxTurns"]:
		if not _whole(config.get(key, 1), 1):
			out.append("'%s' needs a whole number from 1" % key)
	if not config.get("scenarios") is Array or config.scenarios.is_empty():
		out.append("'scenarios' needs at least one entry")
		return out
	if not config.get("groups", {}) is Dictionary:
		out.append("'groups' needs an object")
		return out
	var names := {}
	var used := {}
	var groups: Dictionary = config.get("groups", {})
	for scenario: Variant in config.scenarios:
		if not scenario is Dictionary:
			out.append("each scenario needs to be an object")
			continue
		var label := _text(scenario, "name")
		if label == "" or names.has(label) or _text(scenario, "bot") == "":
			out.append("each scenario needs a 'bot' and a 'name' of its own ('%s')" % label)
		names[label] = true
		if not _whole(scenario.get("games", 1), 1):
			out.append("%s: 'games' needs a whole number from 1" % label)
		for key: String in scenario:
			if key not in ["name", "bot", "set", "games", "group", "expect"]:
				out.append("%s: unknown key '%s'" % [label, key])
		for key: String in ["set", "expect"]:
			if not scenario.get(key, {}) is Dictionary:
				out.append("%s: '%s' needs an object" % [label, key])
		if scenario.get("expect", {}) is Dictionary:
			for key: String in scenario.get("expect", {}):
				var parts := key.split(".")
				if key not in ["winRate", "unfinished"] and (parts.size() != 2 or parts[1] not in ["mean", "p10", "median", "p90"]):
					out.append("%s: expect '%s' is not winRate, unfinished or <metric>.mean, .p10, .median, .p90" % [label, key])
				if not _band(scenario.expect[key]):
					out.append("%s: expect '%s' needs [low, high], null for no limit" % [label, key])
		if not scenario.has("group"):
			continue
		var group := _text(scenario, "group")
		if group == "":
			out.append("%s: 'group' needs a name" % label)
			continue
		used[group] = used.get(group, 0) + 1
		if not groups.has(group):
			out.append("%s: 'groups' has no '%s'" % [label, group])
	for group: String in groups:
		if not groups[group] is Dictionary:
			out.append("groups.%s: needs an object" % group)
			continue
		for key: String in groups[group]:
			if key != "maxGap":
				out.append("groups.%s: unknown key '%s'" % [group, key])
		if not _number(groups[group].get("maxGap")):
			out.append("groups.%s: 'maxGap' needs a number" % group)
		if used.get(group, 0) < 2:
			out.append("groups.%s: a gap needs at least two scenarios with this group" % group)
	return out


static func _text(from: Dictionary, key: String) -> String:
	return from[key] if from.get(key) is String else ""


static func _number(value: Variant) -> bool:
	return value is int or value is float and is_finite(value)


# JSON.parse_string makes every number a float, so 2000.0 is whole too.
static func _whole(value: Variant, least: int) -> bool:
	return _number(value) and value >= least and value <= MOST and value == floorf(value)


# Two limits, at least one of them a number, the lower one first.
static func _band(value: Variant) -> bool:
	if not (value is Array and value.size() == 2):
		return false
	if value[0] == null or value[1] == null:
		return _number(value[0]) or _number(value[1])
	return _number(value[0]) and _number(value[1]) and value[0] <= value[1]


static func _checks(expect: Dictionary, played: Dictionary, range95: Array[float], unfinished: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var bands := {"unfinished": [null, 0.0]}
	bands.merge(expect, true)
	for key: String in bands:
		var low: float = -INF if bands[key][0] == null else float(bands[key][0])
		var high: float = INF if bands[key][1] == null else float(bands[key][1])
		var value := 0.0
		var from := 0.0
		var to := 0.0
		if key == "winRate":
			value = played.winRate
			from = range95[0]
			to = range95[1]
		elif key == "unfinished":
			# Judged as it is: one game in 200,000 is not none.
			value = maxf(_round(unfinished), 0.0001) if unfinished > 0 else 0.0
			from = unfinished
			to = unfinished
		else:
			var parts := key.split(".")
			if not played.stats.has(parts[0]):
				out.append({"key": key, "verdict": "outside", "message": "the rules' metrics have no '%s'" % parts[0]})
				continue
			value = played.stats[parts[0]][parts[1]]
			from = value
			to = value
		out.append(_verdict(key, value, from, to, low, high))
	return out


# inside or outside only when the whole interval is; a rate whose interval crosses a limit needs more games to tell.
static func _verdict(key: String, value: float, from: float, to: float, low: float, high: float) -> Dictionary:
	var verdict := "inside" if from >= low and to <= high else "outside" if to < low or from > high else "unclear"
	var band := "at most %s" % high if low == -INF else "at least %s" % low if high == INF else "%s to %s" % [low, high]
	var message := "%s is %s, wanted %s" % [key, value, band]
	if verdict == "unclear":
		message += " (%s %s to %s; play more games)" % ["95%:" if key == "winRate" else "could be", _round(from), _round(to)]
	return {"key": key, "value": value, "verdict": verdict, "message": message}


# Scenarios that share a "group" are choices beside each other (weapons, decks): the gap from the best to the worst.
static func _groups(config: Dictionary, played: Array[Dictionary]) -> Array[Dictionary]:
	var members := {}
	for i in played.size():
		var group: String = config.scenarios[i].get("group", "")
		if group != "":
			members.get_or_add(group, []).append(played[i])
	var out: Array[Dictionary] = []
	for group: String in members:
		var best: Dictionary = members[group][0]
		var worst: Dictionary = members[group][0]
		for one: Dictionary in members[group]:
			if one.winRate > best.winRate:
				best = one
			if one.winRate < worst.winRate:
				worst = one
		var gap := _round(best.winRate - worst.winRate)
		# Every member counts: one with few games may be the best or the worst after all.
		var lows: Array = members[group].map(func(one: Dictionary) -> float: return one.winRate95[0])
		var highs: Array = members[group].map(func(one: Dictionary) -> float: return one.winRate95[1])
		var from: float = maxf(0.0, lows.max() - highs.min())
		var to: float = highs.max() - lows.min()
		var limit: float = config.groups[group].maxGap
		out.append({"name": group, "best": best.name, "worst": worst.name, "gap": gap, "checks": [_verdict("gap", gap, from, to, -INF, limit)]})
	return out


static func _stats(values: PackedFloat64Array) -> Dictionary:
	var sorted := values.duplicate()
	sorted.sort()
	var sum := 0.0
	for value in values:
		sum += value
	var at := func(share: float) -> float: return _round(sorted[int(share * (sorted.size() - 1))])
	return {"n": values.size(), "mean": _round(sum / values.size()), "p10": at.call(0.1), "median": at.call(0.5), "p90": at.call(0.9)}


static func _round(value: float) -> float:
	return floorf(value * 10000 + 0.5) / 10000
