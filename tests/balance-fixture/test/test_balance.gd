extends GutTest

const BalanceSim := preload("res://tools/balance/balance_sim.gd")


func test_every_fight_is_inside_its_band() -> void:
	var report := BalanceSim.run(JSON.parse_string(FileAccess.get_file_as_string("res://balance.json")))
	assert_true(report.ok, str(report.get("failed", report.get("error"))))
