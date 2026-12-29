extends GutTest
# Beside the duel: every mistake in balance.json, and an error in the rules, is named.

const BalanceSim := preload("res://tools/balance/balance_sim.gd")
const Duel := preload("res://tools/balance/duel_rules.gd")


class Broken extends "res://tools/balance/duel_rules.gd":
	func act(state: Variant, _action: Variant, _luck: Luck) -> void:
		state.enemy -= state.no_such_key


func _two(more: Dictionary) -> Dictionary:
	return {"games": 50, "scenarios": [{"name": "a", "bot": "careful", "group": "weapon"}, {"name": "b", "bot": "careful", "group": "weapon"}]}.merged(more)


func _message(config: Dictionary) -> String:
	var report := BalanceSim.run(config, Duel.new())
	assert_false(report.ok)
	return report.get("error", {}).get("message", "")


class Refusing extends "res://tools/balance/duel_rules.gd":
	func start(settings: Dictionary, luck: Luck) -> Variant:
		if settings.has("weapn"):
			push_error("no setting 'weapn'")
		return super(settings, luck)


class Odd extends "res://tools/balance/duel_rules.gd":
	func metrics(_state: Variant) -> Dictionary:
		return {"ratio": NAN}


func test_a_mistake_in_groups_is_named() -> void:
	assert_eq(_message(_two({"groups": {"weapon": {"maxgap": 0.1}}})), "groups.weapon: unknown key 'maxgap'; groups.weapon: 'maxGap' needs a number")
	assert_eq(_message(_two({"groups": {"weapon": {}}})), "groups.weapon: 'maxGap' needs a number")
	assert_eq(_message(_two({"groups": {"wepon": {"maxGap": 0.1}}})), "a: 'groups' has no 'weapon'; b: 'groups' has no 'weapon'; groups.wepon: a gap needs at least two scenarios with this group")
	assert_eq(_message(_two({"groups": {"weapon": {"maxGap": 0.1}, "armour": {"maxGap": 0.1}}})), "groups.armour: a gap needs at least two scenarios with this group")
	assert_true(BalanceSim.run(_two({"groups": {"weapon": {"maxGap": 0.1}}}), Duel.new()).ok, "the same file without a mistake")


func test_values_of_the_wrong_kind_are_named() -> void:
	assert_eq(_message({"schema": "x/1", "seed": 1.5, "games": "9", "maxTurns": 0, "scenarios": []}), "'schema' is not hyperdot-balance/1; 'seed' needs a whole number; 'games' needs a whole number from 1; 'maxTurns' needs a whole number from 1; 'scenarios' needs at least one entry")
	assert_eq(_message({"scenarios": [7, {"name": "a", "bot": "careful", "set": [], "expect": {"winRate": [0.9, 0.1], "turns.p10": [null, null], "turns.p90": ["1", 2]}}]}), "each scenario needs to be an object; a: 'set' needs an object; a: expect 'winRate' needs [low, high], null for no limit; a: expect 'turns.p10' needs [low, high], null for no limit; a: expect 'turns.p90' needs [low, high], null for no limit")
	assert_eq(_message({"schema": 5, "scenarios": [{"name": "a", "bot": "careful", "group": 5, "expct": {}}]}), "'schema' is not hyperdot-balance/1; a: unknown key 'expct'; a: 'group' needs a name")
	assert_eq(_message({"groups": {"weapon": 3}, "scenarios": [{"name": "a", "bot": "careful"}]}), "groups.weapon: needs an object")
	assert_eq(BalanceSim.run({"scenarios": [{"name": "a", "bot": "careful"}]}).error.code, "balance-no-rules")
	assert_eq(BalanceSim.run({"rules": "res://test/test_balance.gd", "scenarios": [{"name": "a", "bot": "careful"}]}).error.code, "balance-no-rules")


func test_an_error_in_the_rules_or_the_bot_stops_the_run() -> void:
	var report := BalanceSim.run(_two({"groups": {"weapon": {"maxGap": 0.1}}}), Broken.new())
	assert_eq(report.get("error", {}).get("code"), "balance-rules-failed")
	assert_string_contains(report.error.message, "a: Invalid access to property or key 'no_such_key'")
	assert_engine_error_count(1, "stopped at the first error")
	report = BalanceSim.run({"scenarios": [{"name": "a", "bot": "carefull"}]}, Duel.new())
	assert_string_contains(str(report.get("error")), "carefull")
	assert_engine_error("carefull")


func test_a_setting_the_rules_refuse_and_a_metric_that_is_no_number_stop_the_run() -> void:
	var report := BalanceSim.run({"scenarios": [{"name": "a", "bot": "careful", "set": {"weapn": "axe"}}]}, Refusing.new())
	assert_string_contains(report.error.message, "a: no setting 'weapn'")
	assert_push_error("no setting 'weapn'")
	report = BalanceSim.run({"scenarios": [{"name": "a", "bot": "careful"}]}, Odd.new())
	assert_string_contains(report.error.message, "for 'ratio', not a finite number")


func test_a_third_choice_with_few_games_leaves_the_gap_unclear() -> void:
	var config := {"groups": {"weapon": {"maxGap": 0.3}}, "scenarios": []}
	for games in [2000, 2000, 2]:
		config.scenarios.append({"name": str(config.scenarios.size()), "bot": "careful", "group": "weapon", "games": games, "set": {"enemyHp": 45, "enemyHit": 8}})
	assert_eq(BalanceSim.run(config, Duel.new()).groups[0].checks[0].verdict, "unclear")


func test_one_unfinished_game_in_many_still_fails() -> void:
	var check: Dictionary = BalanceSim._checks({}, {}, [0.0, 1.0] as Array[float], 0.000005)[0]
	assert_eq([check.verdict, check.value], ["outside", 0.0001])
