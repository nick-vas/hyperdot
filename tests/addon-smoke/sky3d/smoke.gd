extends "res://smoke_base.gd"


func run() -> void:
	var wind := Wind.new()
	wind.name = "Wind"
	get_tree().root.add_child(wind)
	wind.strength = 12.0
	wind.direction_degrees = 90.0
	var sky: Node = load("res://addons/sky_3d/src/Sky3D.gd").new()
	sky.add_child(load("res://joins/sky_clock.gd").new())
	add_child(sky)
	await frames(3)
	check(is_equal_approx(sky.current_time, 18.5) or absf(sky.current_time - 18.5) < 0.01, "sky_clock.gd holds the clock at --hour=18.5 (%.2f)" % sky.current_time)
	check(absf(Performance.get_custom_monitor(&"sky/hour") - 18.5) < 0.02, "and reports the hour as a monitor")
	check(absf(sky.wind_speed - 12.0) < 0.01 and absf(rad_to_deg(sky.wind_direction) + 90.0) < 0.1, "Sky3D gets the kit's wind, turned round")


class Wind extends Node:
	var strength := 0.0
	var direction_degrees := 0.0
