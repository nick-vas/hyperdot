## Floats a RigidBody3D on WaterWaves (#412): each point below the surface pushes up in proportion to how deep it is, so the
## body settles with its points float_depth under the water and rocks with the waves, and the water drags at it. Add it as
## a child of the body, and lower the body's centre of mass as a hull's ballast does (center_of_mass_mode Custom, about a
## third of its height below its middle): without it a box with its points at the bottom rolls over in waves, at any drag
## (tests/Test-Water.ps1). Buoyancy.cs is the C# twin. .agents/skills/godot-shaders-vfx/water.md.
extends Node

@export var waves: WaterWaves
## Points on the body, in its local space: its bottom corners, or a few along a hull's keel.
@export var points := PackedVector3Array([Vector3(-0.5, -0.5, -0.5), Vector3(0.5, -0.5, -0.5), Vector3(-0.5, -0.5, 0.5), Vector3(0.5, -0.5, 0.5)])
## How deep the points sit in calm water. The body stays upright while the points' mean squared distance from its centre
## across the tilt (x squared, or z squared) over float_depth exceeds how far they sit below its centre of mass: for the
## default corners of a 1 m box, 0.25 / 0.25 against 0.5. With float_depth 0.5 the two are equal (neutral: nothing rights
## it), and deeper it rolls over in calm water.
@export var float_depth := 0.25
## The depth past which a point pushes no harder: the body's height. While every point is past it nothing rights the body.
@export var max_depth := 1.0
## The body's linear and angular damping when every point is under (Godot's own damping, scaled by the share of points
## under; it is added to the project's default).
@export var drag := 4.0

@onready var body := get_parent() as RigidBody3D


func _physics_process(_delta: float) -> void:
	if body == null or waves == null or points.is_empty():
		return
	var gravity := body.get_gravity().length() * body.gravity_scale
	var per_point := body.mass * gravity / points.size() / float_depth
	var under := 0
	for point in points:
		var world := body.global_transform * point
		var depth := waves.height_at(world.x, world.z) - world.y
		if depth > 0.0:
			under += 1
			# Capped, so a body thrown deep comes up without being shot out of the water.
			body.apply_force(Vector3.UP * per_point * minf(depth, max_depth), world - body.global_position)
	# Godot's damping, not a force against the velocity: it is integrated stably at any physics rate.
	var share := float(under) / points.size()
	body.linear_damp = drag * share
	body.angular_damp = drag * share
