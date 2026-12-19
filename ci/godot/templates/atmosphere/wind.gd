## One wind for the whole game (#411): add as an autoload named Wind (Project Settings > Globals). It sets the global
## shader uniforms of wind.gdshaderinc every frame, so foliage, water and cloud shaders read the same wind, and computes
## the same velocity on the CPU for particles and physics. The C# twin is Wind.cs (use one or the other).
## .agents/skills/lighting/atmosphere.md; tests/Test-Atmosphere.ps1 measures it.
##
##   Wind.direction_degrees = 90.0           # blowing toward +X
##   var push := Wind.velocity_at(leaf.global_position, Wind.time)
##   Wind.blow_particles($Rain, 0.2)         # rain leans with the wind
extends Node

## The direction it blows toward, in degrees on the ground: 0 toward -Z, 90 toward +X (as the lighting skill gives a
## sun's azimuth).
@export_range(0.0, 360.0) var direction_degrees := 0.0
## The steady speed, metres a second (a breeze 3, a strong wind 12, a gale 20).
@export_range(0.0, 60.0) var strength := 3.0
## The gusts' extra speed on top, metres a second.
@export_range(0.0, 60.0) var gust_strength := 2.0
## Seconds since the wind started; the shaders read the same.
var time := 0.0

## WIND_GUST_LENGTH in wind.gdshaderinc.
const GUST_LENGTH := 24.0

# Once per run: the globals outlive the node, and adding them again is an engine error.
static var _declared := false


func _enter_tree() -> void:
	# Declared here when project.godot does not, before the first scene loads its shaders. (RenderingServer's own list of
	# globals is for the editor: outside it, reading it is an error.)
	# Added with the values to start from: setting a global in the frame it is added fails.
	var dir := direction()
	if _declared:
		return
	_declared = true
	if not ProjectSettings.has_setting("shader_globals/wind"):
		RenderingServer.global_shader_parameter_add("wind", RenderingServer.GLOBAL_VAR_TYPE_VEC4, Vector4(dir.x, dir.y, strength, gust_strength))
	if not ProjectSettings.has_setting("shader_globals/wind_time"):
		RenderingServer.global_shader_parameter_add("wind_time", RenderingServer.GLOBAL_VAR_TYPE_FLOAT, time)


func _process(delta: float) -> void:
	time += delta
	_publish()


func _publish() -> void:
	var dir := direction()
	RenderingServer.global_shader_parameter_set("wind", Vector4(dir.x, dir.y, strength, gust_strength))
	RenderingServer.global_shader_parameter_set("wind_time", time)


## The direction it blows toward on the ground, as (world x, world z), unit length.
func direction() -> Vector2:
	var angle := deg_to_rad(direction_degrees)
	return Vector2(sin(angle), -cos(angle))


## How much of the gusts' speed blows at a world position at time t: 0 to 1 (wind_gust in the shader).
func gust_at(world_pos: Vector3, t: float) -> float:
	var dir := direction()
	var along := world_pos.x * dir.x + world_pos.z * dir.y
	var across := -world_pos.x * dir.y + world_pos.z * dir.x
	var phase := (along - t * maxf(strength, 1.0)) * (TAU / GUST_LENGTH) + 0.8 * sin(across * 0.13)
	return 0.5 + 0.5 * sin(phase)


## The wind's velocity at a world position at time t, metres a second (wind_at in the shader).
func velocity_at(world_pos: Vector3, t: float) -> Vector3:
	var dir := direction()
	var speed := strength + gust_strength * gust_at(world_pos, t)
	return Vector3(dir.x, 0.0, dir.y) * speed


## Leans GPU particles with the wind: their ParticleProcessMaterial's gravity becomes Godot's gravity plus the wind at
## the emitter times drag (0.1 for rain, 0.5 for snow or dust, 1 for smoke). Call it when the wind changes, or each
## frame for gusts.
func blow_particles(particles: GPUParticles3D, drag: float) -> void:
	var material := particles.process_material as ParticleProcessMaterial
	if material == null:
		return
	var down := float(ProjectSettings.get_setting("physics/3d/default_gravity")) * Vector3.DOWN
	material.gravity = down + velocity_at(particles.global_position if particles.is_inside_tree() else particles.position, time) * drag
