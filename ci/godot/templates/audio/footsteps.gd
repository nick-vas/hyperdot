## Footsteps that follow the ground (#417): every `stride` metres walked, a ray down finds what is underfoot and the sound
## for that surface plays. Put it at the character's feet (a child of the character, at the soles) with an
## AudioStreamPlayer3D. Footsteps.cs is the C# twin. .agents/skills/game-audio/space.md.
##
## The surface comes from, in order: a "surface" metadata on the collider; for a GridMap, the name of the cell's item in its
## MeshLibrary; the first of the collider's groups that `sounds` has; its physics_material_override's resource_name;
## otherwise "default". surface_of() is static, so impact effects (bullet holes, sparks, dust) use the same table.
class_name Footsteps
extends Node3D

signal stepped(surface: StringName)

## The player the steps play on.
@export var player: AudioStreamPlayer3D
## One stream per surface, an AudioStreamRandomizer for variation; "default" for anything else.
@export var sounds: Dictionary[StringName, AudioStream] = {}
## Metres between steps: the character's stride (about 0.7 walking, 1.2 running); 0 or less for none (steps
## only from step()).
@export var stride := 0.7
## How far down the ray looks. Off the ground (a jump, a ledge) it finds nothing and no step plays.
@export var ray_length := 0.6
@export_flags_3d_physics var collision_mask := 1

var last_surface := &""
var _travelled := 0.0
var _last := Vector3.ZERO


func _ready() -> void:
	_last = global_position


func _physics_process(_delta: float) -> void:
	var now := global_position
	var moved := Vector2(now.x - _last.x, now.z - _last.z).length()
	_last = now
	if stride <= 0.0:
		_travelled = 0.0
		return
	_travelled += moved
	if _travelled >= stride:
		_travelled = fmod(_travelled, stride)
		step()


## Plays the step for what is underfoot now (call it from an animation's foot-down event instead of the stride, if the
## character is animated). Returns the surface, or "" when nothing is underfoot.
func step() -> StringName:
	var surface := surface_below()
	if surface == &"":
		return surface
	last_surface = surface
	var stream: AudioStream = sounds.get(surface, sounds.get(&"default"))
	if player != null and stream != null:
		player.stream = stream
		player.play()
	stepped.emit(surface)
	return surface


func surface_below() -> StringName:
	var from := global_position + Vector3.UP * 0.1
	var query := PhysicsRayQueryParameters3D.create(from, global_position + Vector3.DOWN * ray_length, collision_mask)
	var owner_body := get_parent() as CollisionObject3D
	if owner_body != null:
		query.exclude = [owner_body.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	# A collider freed this frame comes back null: no step rather than a default one.
	if hit.is_empty() or hit.collider == null:
		return &""
	return surface_of(hit.collider, hit.position, sounds.keys())


## The surface of collider at point (world), among known; "default" when nothing names one.
static func surface_of(collider: Object, point: Vector3, known: Array) -> StringName:
	if collider == null:
		return &"default"
	if collider.has_meta(&"surface"):
		return StringName(collider.get_meta(&"surface"))
	var grid := collider as GridMap
	if grid != null and grid.mesh_library != null:
		# The point is on the cell's top face: a little below it is inside the cell.
		var item := grid.get_cell_item(grid.local_to_map(grid.to_local(point + Vector3.DOWN * 0.01)))
		if item != GridMap.INVALID_CELL_ITEM:
			var item_name := StringName(grid.mesh_library.get_item_name(item))
			if item_name in known:
				return item_name
	var node := collider as Node
	if node != null:
		for group in node.get_groups():
			if group in known:
				return group
	# StaticBody3D and RigidBody3D have one.
	var material: Variant = collider.get(&"physics_material_override")
	if material is PhysicsMaterial:
		var material_name := StringName((material as PhysicsMaterial).resource_name)
		if material_name in known:
			return material_name
	return &"default"
