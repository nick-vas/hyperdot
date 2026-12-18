## The water's waves on the CPU (#412): the same Gerstner sum as water_waves.gdshaderinc, so buoyancy and "is the camera
## under water" agree with the picture. It sets the material's wave_time every frame and reads the waves from it, so the
## two cannot drift. WaterWaves.cs is the C# twin. .agents/skills/godot-shaders-vfx/water.md.
class_name WaterWaves
extends Node

const GRAVITY := 9.81
const WAVE_PARAMETERS: Array[StringName] = [&"wave_a", &"wave_b", &"wave_c"]

## The water's ShaderMaterial (water.gdshader, or any shader including water_waves.gdshaderinc).
@export var material: ShaderMaterial
## The height of the water at rest (the water mesh's y).
@export var level := 0.0

var time := 0.0
var waves: Array[Vector4] = []


func _ready() -> void:
	refresh()


## Reads the waves from the material again: call it after changing them.
func refresh() -> void:
	waves.clear()
	for parameter in WAVE_PARAMETERS:
		var wave: Variant = material.get_shader_parameter(parameter) if material != null else null
		# A uniform left at its default reads null: the shader's defaults, which must match these.
		waves.append(wave if wave is Vector4 else default_wave(parameter))


func _process(delta: float) -> void:
	time += delta
	if material != null:
		material.set_shader_parameter(&"wave_time", time)


## The water's height at world point (x, z) now.
func height_at(x: float, z: float) -> float:
	return level + height(waves, Vector2(x, z), time)


## True when point is below the surface (the camera's position: switch the underwater fog and tint on this).
func is_under(point: Vector3) -> bool:
	return point.y < height_at(point.x, point.z)


static func default_wave(parameter: StringName) -> Vector4:
	match parameter:
		&"wave_a": return Vector4(1.0, 0.0, 0.25, 8.0)
		&"wave_b": return Vector4(0.6, 0.8, 0.2, 5.0)
		_: return Vector4(-0.4, 0.9, 0.15, 3.0)


## How far the surface point that rests at p (world x, z) has moved at time t.
static func displacement(wave_list: Array[Vector4], p: Vector2, t: float) -> Vector3:
	var offset := Vector3.ZERO
	for wave in wave_list:
		var k := TAU / wave.w
		var d := Vector2(wave.x, wave.y).normalized()
		var f := k * (d.dot(p) - sqrt(GRAVITY / k) * t)
		var a := wave.z / k
		offset += Vector3(d.x * a * cos(f), a * sin(f), d.y * a * cos(f))
	return offset


## The height above the rest level at world point p (x, z). Gerstner waves move points sideways too, so the point over p
## rested somewhere else: find it (each step multiplies the error by at most the steepnesses' sum, 0.6 by default), then take
## its height. displacement(p).y would be the height of a neighbour, off by up to the steepness times the amplitude.
static func height(wave_list: Array[Vector4], p: Vector2, t: float) -> float:
	var rest := p
	for i in 8:
		var moved := displacement(wave_list, rest, t)
		rest = p - Vector2(moved.x, moved.z)
	return displacement(wave_list, rest, t).y
