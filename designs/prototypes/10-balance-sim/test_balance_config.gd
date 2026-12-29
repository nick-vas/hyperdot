extends GutTest
# What tests/balance-fixture would hold beside the duel: every mistake in balance.json, and an error in the rules, is named.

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


func test_a_mistake_in_groups_is_named() -> void:
	assert_eq(_message(_two({"groups": {"weapon": {"maxgap": 0.1}}})), "groups.weapon: unknown key 'maxgap'; groups.weapon: 'maxGap' needs a number")
	assert_eq(_message(_two({"groups": {"weapon": {}}})), "groups.weapon: 'maxGap' needs a number")
	assert_eq(_message(_two({"groups": {"wepon": {"maxGap": 0.1}}})), "a: 'groups' has no 'weapon'; b: 'groups' has no 'weapon'; groups.wepon: a gap needs at least two scenarios with this group")
	assert_eq(_message(_two({"groups": {"weapon": {"maxGap": 0.1}, "armour": {"maxGap": 0.1}}})), "groups.armour: a gap needs at least two scenarios with this group")
	assert_true(BalanceSim.run(_two({"groups": {"weapon": {"maxGap": 0.1}}}), Duel.new()).ok, "the same file without a mistake")


func test_an_error_in_the_rules_or_the_bot_stops_the_run() -> void:
	var report := BalanceSim.run(_two({"groups": {"weapon": {"maxGap": 0.1}}}), Broken.new())
	assert_eq(report.get("error", {}).get("code"), "balance-rules-failed")
	assert_string_contains(report.error.message, "a: Invalid access to property or key 'no_such_key'")
	assert_engine_error_count(1, "stopped at the first error")
	report = BalanceSim.run({"scenarios": [{"name": "a", "bot": "carefull"}]}, Duel.new())
	assert_string_contains(str(report.get("error")), "carefull")
	assert_engine_error("carefull")
