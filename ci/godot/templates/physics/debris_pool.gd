## Debris that cannot pile up without bound (#416): `capacity` RigidBody3D pieces made once and reused. spawn() takes a
## free piece, or the oldest one in use when all are taken, so a long fight never simulates more than `capacity` bodies.
## A piece goes back after `lifetime` seconds, shrinking over the last `shrink` of them. shatter() swaps a whole object
## for its pre-cut pieces (a scene of MeshInstance3D cells from Blender's Cell Fracture, with the whole object's origin).
## Put one in the level, at the origin. DebrisPool.cs is the C# twin. .agents/skills/physics/SKILL.md.
class_name DebrisPool
extends Node3D

## A piece went back to the pool, at the end of its life or taken for a newer one.
signal recycled(body: RigidBody3D)

## How many pieces exist at most. A physics step with 1,600 boxes in a heap took 4 ms under Jolt and 18 to 28 ms
## under GodotPhysics on the kit's machine: measure yours with bench -Sweep.
@export var capacity := 64
## Seconds a piece lives.
@export var lifetime := 8.0
## Seconds at the end of its life over which a piece shrinks away instead of vanishing.
@export var shrink := 0.5
## Debris on its own layer, colliding with the world (layer 1) and not with itself if the mask leaves the layer out.
@export_flags_3d_physics var collision_layer := 4
@export_flags_3d_physics var collision_mask := 1

var _bodies: Array[RigidBody3D] = []
var _meshes: Array[MeshInstance3D] = []
var _shapes: Array[CollisionShape3D] = []
## Seconds each piece has lived; below 0 when it is free.
var _age: Array[float] = []
## The scale each piece's mesh is drawn at (the body itself is never scaled).
var _size: Array[Vector3] = []
## A convex shape per mesh and scale, made once: create_convex_shape() is too slow for every hit.
static var _convex := {}


func _ready() -> void:
	for i in capacity:
		var body := RigidBody3D.new()
		body.name = "Debris%d" % i
		var mesh := MeshInstance3D.new()
		var shape := CollisionShape3D.new()
		body.add_child(mesh)
		body.add_child(shape)
		add_child(body)
		_bodies.append(body)
		_meshes.append(mesh)
		_shapes.append(shape)
		_age.append(-1.0)
		_size.append(Vector3.ONE)
		_park(i)


## Pieces in use now.
func active_count() -> int:
	var n := 0
	for age in _age:
		if age >= 0.0:
			n += 1
	return n


## A piece with this mesh and shape at `at` (world), moving at `velocity` and spinning at `spin` (radians a second).
## A scale in `at` goes to the mesh, not the body (a scaled RigidBody3D is put back to scale 1 by the physics server):
## give a shape already at that size, as shatter() does. Takes the oldest piece in use when none is free; null when
## capacity is 0.
func spawn(mesh: Mesh, shape: Shape3D, at: Transform3D, velocity := Vector3.ZERO, spin := Vector3.ZERO, mass := 1.0) -> RigidBody3D:
	if _bodies.is_empty():
		return null
	var i := _age.find(-1.0)
	if i < 0:
		i = _oldest()
		recycled.emit(_bodies[i])
	var body := _bodies[i]
	_size[i] = at.basis.get_scale()
	_meshes[i].mesh = mesh
	_meshes[i].scale = _size[i]
	_shapes[i].shape = shape
	body.mass = mass
	body.global_transform = Transform3D(at.basis.orthonormalized(), at.origin)
	body.collision_layer = collision_layer
	body.collision_mask = collision_mask
	body.visible = true
	body.freeze = false
	body.sleeping = false
	body.linear_velocity = velocity
	body.angular_velocity = spin
	_age[i] = 0.0
	return body


## Hides `whole` and throws its pre-cut pieces outwards from `from` (world) at `speed` metres a second. `pieces` is a
## scene whose MeshInstance3D children are the cells, placed as they sit in the whole object. Returns how many it threw.
func shatter(whole: Node3D, pieces: PackedScene, from: Vector3, speed := 4.0) -> int:
	var cut := pieces.instantiate()
	var thrown := 0
	for cell in _cells(cut):
		var at := whole.global_transform * _relative(cell, cut)
		var out := at.origin - from
		var velocity := (out.normalized() if out.length() > 0.001 else Vector3.UP) * speed
		if spawn(cell.mesh, convex_shape(cell.mesh, at.basis.get_scale()), at, velocity) != null:
			thrown += 1
	cut.free()
	whole.visible = false
	var body := whole as CollisionObject3D
	if body != null:
		body.collision_layer = 0
		body.collision_mask = 0
	return thrown


## A convex shape of `mesh` at `size`, made once per mesh and size.
static func convex_shape(mesh: Mesh, size := Vector3.ONE) -> Shape3D:
	var key := [mesh, size.snappedf(0.001)]
	if not _convex.has(key):
		var shape := mesh.create_convex_shape() as ConvexPolygonShape3D
		var points := shape.points
		for p in points.size():
			points[p] *= size
		shape.points = points
		_convex[key] = shape
	return _convex[key]


func _physics_process(delta: float) -> void:
	for i in _age.size():
		if _age[i] < 0.0:
			continue
		_age[i] += delta
		var left := lifetime - _age[i]
		if left <= 0.0:
			_park(i)
			recycled.emit(_bodies[i])
		elif left < shrink:
			# Scale the mesh, never the body: a scaled RigidBody3D collides wrongly.
			_meshes[i].scale = _size[i] * maxf(left / shrink, 0.01)


func _oldest() -> int:
	var best := 0
	for i in _age.size():
		if _age[i] > _age[best]:
			best = i
	return best


## A free piece: frozen, hidden and on no layer, so the physics server skips it.
func _park(i: int) -> void:
	var body := _bodies[i]
	body.freeze = true
	body.visible = false
	body.collision_layer = 0
	body.collision_mask = 0
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	_age[i] = -1.0


static func _cells(node: Node) -> Array[MeshInstance3D]:
	var found: Array[MeshInstance3D] = []
	for child in node.get_children():
		if child is MeshInstance3D and (child as MeshInstance3D).mesh != null:
			found.append(child)
		found.append_array(_cells(child))
	return found


## The cell's transform relative to the scene's root, without the scene being in the tree.
static func _relative(cell: Node3D, top: Node) -> Transform3D:
	var t := cell.transform
	var parent := cell.get_parent()
	while parent != null and parent != top:
		if parent is Node3D:
			t = (parent as Node3D).transform * t
		parent = parent.get_parent()
	return t
