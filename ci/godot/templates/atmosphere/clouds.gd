## The cloud layer (#411): put one in the scene. It sets the clouds global uniform that clouds_sky.gdshader and
## cloud_shadow.gdshader read, and computes the same cover on the CPU (is the player in shade? how dark should the light
## probe be?). It needs the Wind autoload (wind.gd): the layer drifts with the wind. The C# twin is Clouds.cs.
## .agents/skills/lighting/atmosphere.md; tests/Test-Atmosphere.ps1 measures it.
extends Node

## 0 clear sky to 1 overcast.
@export_range(0.0, 1.0) var coverage := 0.45
## The size of a cloud, metres.
@export_range(10.0, 10000.0) var cloud_size := 600.0
## The layer's height, metres.
@export_range(10.0, 20000.0) var height := 1500.0
## The softness of the edges: 0.05 crisp to 0.5 hazy.
@export_range(0.01, 1.0) var softness := 0.15
## The sky's ShaderMaterial (clouds_sky.gdshader), to touch every frame so reflections and sky light follow the clouds:
## Godot redraws a sky's radiance when its material changes, not when a global uniform does (a radiance update a frame).
## Empty, reflections keep the clouds they had until the camera moves.
@export var sky_material: ShaderMaterial

# Once per run: the global outlives the node, and adding it again (the next level's Clouds) is an engine error.
static var _declared := false


func _enter_tree() -> void:
	# Added with the values to start from: setting a global in the frame it is added fails.
	if not _declared and not ProjectSettings.has_setting("shader_globals/clouds"):
		RenderingServer.global_shader_parameter_add("clouds", RenderingServer.GLOBAL_VAR_TYPE_VEC4, Vector4(coverage, cloud_size, height, softness))
	_declared = true


func _process(_delta: float) -> void:
	_publish()


func _publish() -> void:
	RenderingServer.global_shader_parameter_set("clouds", Vector4(coverage, cloud_size, height, softness))
	if sky_material != null:
		sky_material.set_shader_parameter("refresh", float(Engine.get_process_frames() % 4096))


# cloud_hash in the shader, in float32 vectors as the GPU computes it.
static func _hash(p: Vector2) -> float:
	var p3 := Vector3(p.x, p.y, p.x) * 0.1031
	p3 = p3 - p3.floor()
	var d := p3.dot(Vector3(p3.y, p3.z, p3.x) + Vector3(33.33, 33.33, 33.33))
	p3 += Vector3(d, d, d)
	var h := (p3.x + p3.y) * p3.z
	return h - floorf(h)


static func _noise(p: Vector2) -> float:
	var i := p.floor()
	var f := p - i
	var u := f * f * (Vector2(3.0, 3.0) - 2.0 * f)
	var a := _hash(i)
	var b := _hash(i + Vector2(1.0, 0.0))
	var c := _hash(i + Vector2(0.0, 1.0))
	var d := _hash(i + Vector2(1.0, 1.0))
	return lerpf(lerpf(a, b, u.x), lerpf(c, d, u.x), u.y)


static func _fbm(p: Vector2) -> float:
	var total := 0.0
	var amplitude := 0.5
	for octave in 4:
		total += amplitude * _noise(p)
		p = p * 2.03 + Vector2(17.1, 9.2)
		amplitude *= 0.5
	return total / 0.9375


## The cover at a point of the layer (world x, z) at the Wind's time: 0 clear sky to 1 thick cloud (cloud_cover).
func cover_at(xz: Vector2, wind: Node) -> float:
	var dir: Vector2 = wind.direction()
	var drift: Vector2 = dir * float(wind.strength) * float(wind.time)
	var n := _fbm((xz - drift) / maxf(cloud_size, 0.001))
	var threshold := 1.0 - coverage
	return smoothstep(threshold - softness * 0.5, threshold + softness * 0.5, n)


## How much sunlight reaches a world point through the layer: 1 in the open, 1 - shadow under thick cloud
## (cloud_light). to_sun is the direction toward the sun, unit length.
func light_at(world_pos: Vector3, to_sun: Vector3, shadow: float, wind: Node) -> float:
	if to_sun.y <= 0.001 or world_pos.y >= height:
		return 1.0
	var xz := Vector2(world_pos.x, world_pos.z) + Vector2(to_sun.x, to_sun.z) * ((height - world_pos.y) / to_sun.y)
	return 1.0 - shadow * cover_at(xz, wind)
