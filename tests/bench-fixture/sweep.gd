# bench -Sweep's scene: --cost=<ms> makes every frame that much slower, so p99 follows the value; --cost=error prints an
# engine error, a run the sweep must report as failed. --tier=low, medium or high (low by default) is read by the monitor
# fixture/tier as its place in that list, and --scale=<number> by fixture/scale, held in a 32-bit float as Godot's own
# properties are: what -Expect monitor:<name>=sweep checks (#482).
extends Node2D

const TIERS := ["low", "medium", "high"]

var cost_ms := 0
var tier := 0
var scales := PackedFloat32Array([1.0])


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--cost="):
			var value := arg.trim_prefix("--cost=")
			if value == "error":
				push_error("sweep fixture: --cost=error")
			else:
				cost_ms = int(value)
		elif arg.begins_with("--tier="):
			tier = TIERS.find(arg.trim_prefix("--tier="))
		elif arg.begins_with("--scale="):
			scales[0] = float(arg.trim_prefix("--scale="))
	Performance.add_custom_monitor("fixture/tier", func() -> int: return tier)
	Performance.add_custom_monitor("fixture/scale", func() -> float: return scales[0])


func _process(_delta: float) -> void:
	if cost_ms > 0:
		OS.delay_msec(cost_ms)
