# Dynamic resolution (#414): lowers the viewport's 3D render scale while the GPU takes longer than the budget, and raises
# it again when there is room. Copied from the kit's templates/post (the C# twin is DynamicResolution.cs: copy one, not
# both, as each declares the class); tests/Test-PostProcessing.ps1 runs it under Forward+, Mobile and Compatibility.
#
# Add it as a child of anything in the game's scene. It reads the GPU time Godot measures for the viewport, not the frame
# time: a lower 3D scale only helps when the GPU is the bottleneck, and a frame slowed by scripts or physics would
# otherwise drive the scale to its floor for nothing. The time is the whole viewport's, the UI and screen shaders
# included, which the scale does not shrink: set budget_ms with them in. Only the 3D scene is scaled; the UI stays sharp. On Forward+ set
# the viewport's scaling_3d_mode to FSR 1.0 (rendering/scaling_3d/mode) so the lower scale is upscaled well; Mobile and
# Compatibility upscale bilinearly whatever the setting.
class_name DynamicResolution
extends Node

## The GPU time to stay under, in milliseconds: 16.6 for 60 frames a second, 33.3 for 30.
@export var budget_ms := 16.6
## The lowest 3D scale: below 0.5 the picture turns to mush even with FSR.
@export_range(0.25, 1.0, 0.05) var min_scale := 0.5
@export_range(0.25, 2.0, 0.05) var max_scale := 1.0
## How much the scale changes in one step.
@export_range(0.01, 0.25, 0.01) var step := 0.05
## Frames averaged before each decision: at most one step per window, so the scale does not flicker.
@export_range(1, 240) var window := 30
## Raise the scale only when the average is under budget_ms * headroom. A step up from 0.5 to 0.55 costs about 21% more
## pixels, so with 0.8 the step up stays under budget and the scale does not swing back and forth.
@export_range(0.5, 0.95, 0.05) var headroom := 0.8

var _sum := 0.0
var _count := 0


func _ready() -> void:
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)


func _process(_delta: float) -> void:
	var viewport := get_viewport()
	var ms := RenderingServer.viewport_get_measured_render_time_gpu(viewport.get_viewport_rid())
	if ms <= 0.0:
		return
	_sum += ms
	_count += 1
	if _count < window:
		return
	viewport.scaling_3d_scale = next_scale(viewport.scaling_3d_scale, _sum / _count)
	_sum = 0.0
	_count = 0


## The scale for the next window, from the current one and the average GPU time of the last window.
func next_scale(scale: float, average_ms: float) -> float:
	# Never against the budget: over it the scale does not rise, under it it does not fall, even when a settings menu set
	# it outside min_scale and max_scale.
	if average_ms > budget_ms:
		return minf(scale, maxf(min_scale, snappedf(scale - step, 0.0001)))
	if average_ms < budget_ms * headroom:
		return maxf(scale, minf(max_scale, snappedf(scale + step, 0.0001)))
	return scale
