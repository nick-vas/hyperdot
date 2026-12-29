extends Node3D
# Irregular hitches of two causes, to try Read-BenchTrace.ps1 on.
var _rng := RandomNumberGenerator.new()
var _next := 1.0
var _time := 0.0
var _trace: Object = Engine.get_singleton(&"PerfettoTrace") if Engine.has_singleton(&"PerfettoTrace") else null

func _ready() -> void:
	_rng.seed = 3

func _process(delta: float) -> void:
	_time += delta
	var what := "enemies" if _rng.randf() < 0.5 else "loot"
	if _trace: _trace.begin(what)
	var hitch := _time >= _next
	if hitch: _next = _time + _rng.randf_range(0.3, 1.1)
	OS.delay_usec(_rng.randi_range(30000, 60000) if hitch else 500)
	if _trace: _trace.end()
	if hitch: print("@@hitch ", what)
