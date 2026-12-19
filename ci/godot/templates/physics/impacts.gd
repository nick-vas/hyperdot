## Impact effects as one system (#416): a hit on a surface plays that surface's particles, decal and sound, the surface
## found by Footsteps.surface_of, so footsteps and hits read one table (a "surface" metadata, a GridMap item, a group or
## a PhysicsMaterial's name). Copy ci/godot/templates/audio/footsteps.gd with it. Every kind of effect is capped: bursts
## beyond max_bursts are skipped, decals and voices reuse the oldest; a cap of 0 turns that kind off. Put one in the
## level, at the origin, and call hit() from a ray's or a contact's result. Impacts.cs is the C# twin.
## .agents/skills/physics/SKILL.md.
class_name Impacts
extends Node3D

## What hit() chose: the surface, and whether a burst, a decal and a sound came of it.
signal impacted(surface: StringName, point: Vector3)

## A one-shot particle scene per surface (its root a GPUParticles3D or CPUParticles3D); "default" for anything else.
@export var particles: Dictionary[StringName, PackedScene] = {}
## A decal texture per surface (bullet holes, scorch marks); none for surfaces that keep no mark.
@export var decals: Dictionary[StringName, Texture2D] = {}
## A sound per surface, an AudioStreamRandomizer for variation.
@export var sounds: Dictionary[StringName, AudioStream] = {}
## Metres across a decal, and how deep it projects (into the surface and out of it).
@export var decal_size := 0.3
@export var decal_depth := 0.2
@export var max_bursts := 16
@export var max_decals := 32
@export var max_voices := 8

var _bursts: Array[Node3D] = []
var _decals: Array[Decal] = []
var _next_decal := 0
var _voices: Array[AudioStreamPlayer3D] = []
var _next_voice := 0


## The effects of a hit on collider at point (world), facing normal. Returns the surface.
func hit(collider: Object, point: Vector3, normal: Vector3) -> StringName:
	var known := {}
	for table in [particles, decals, sounds]:
		for key in table:
			known[key] = true
	var surface := Footsteps.surface_of(collider, point, known.keys())
	var facing := _facing(normal)
	var scene: PackedScene = particles.get(surface, particles.get(&"default"))
	if scene != null:
		_burst(scene, Transform3D(facing, point))
	var texture: Texture2D = decals.get(surface, decals.get(&"default"))
	if texture != null:
		_decal(texture, Transform3D(facing, point))
	var stream: AudioStream = sounds.get(surface, sounds.get(&"default"))
	if stream != null:
		_sound(stream, point)
	impacted.emit(surface, point)
	return surface


## Bursts playing now.
func burst_count() -> int:
	var live: Array[Node3D] = []
	for burst in _bursts:
		# A burst frees itself when it finishes.
		if is_instance_valid(burst):
			live.append(burst)
	_bursts = live
	return _bursts.size()


func decal_count() -> int:
	return _decals.size()


func voice_count() -> int:
	return _voices.size()


func _burst(scene: PackedScene, at: Transform3D) -> void:
	if burst_count() >= max_bursts:
		return
	var burst := scene.instantiate() as Node3D
	if burst == null:
		return
	add_child(burst)
	burst.global_transform = at
	if burst is GPUParticles3D or burst is CPUParticles3D:
		burst.set(&"one_shot", true)
		burst.set(&"emitting", true)
		burst.connect(&"finished", burst.queue_free)
	_bursts.append(burst)


func _decal(texture: Texture2D, at: Transform3D) -> void:
	if max_decals <= 0:
		return
	var decal: Decal
	if _decals.size() < max_decals:
		decal = Decal.new()
		add_child(decal)
		_decals.append(decal)
	else:
		decal = _decals[_next_decal]
		_next_decal = (_next_decal + 1) % _decals.size()
	decal.texture_albedo = texture
	decal.size = Vector3(decal_size, decal_depth, decal_size)
	decal.global_transform = at


func _sound(stream: AudioStream, point: Vector3) -> void:
	if max_voices <= 0:
		return
	var voice: AudioStreamPlayer3D
	if _voices.size() < max_voices:
		voice = AudioStreamPlayer3D.new()
		add_child(voice)
		_voices.append(voice)
	else:
		voice = _voices[_next_voice]
		_next_voice = (_next_voice + 1) % _voices.size()
	voice.global_position = point
	voice.stream = stream
	voice.play()


## A basis whose Y is the normal: a Decal projects along its -Y, and a burst's +Y points out of the surface (aim its
## ParticleProcessMaterial's direction at (0, 1, 0): the default, (1, 0, 0), sprays sideways).
static func _facing(normal: Vector3) -> Basis:
	var up := normal.normalized() if normal.length() > 0.001 else Vector3.UP
	var side := Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.99 else Vector3.RIGHT
	var x := side.cross(up).normalized()
	return Basis(x, up, x.cross(up))
