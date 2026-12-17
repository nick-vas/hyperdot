extends SceneTree
# tests/Test-Rigging.ps1's foot scenes: a two-legged skeleton on five grounds, with foot_placement.gd, TwoBoneIK3D and
# foot_align.gd, then the same with the three off. Prints one @@foot JSON line per foot: where the ankle and sole end up
# (read inside skeleton_updated), the same read between frames, and the ankle with the modifiers off.

const ANKLE := 0.08
const TICKS := 120
const LEGS := { "L": -0.1, "R": 0.1 }
## Per scene: the stride (each thigh's swing, degrees), how far each foot is turned out (degrees about up), and the
## skeleton's scale (bones made longer by the inverse, so the character is the same size in the world: an imported
## Mixamo armature carries 0.01).
const RIGS := {
	"flat": { "stride": 0.0, "toe": 0.0, "scale": 1.0 },
	"slope across, toes out": { "stride": 0.0, "toe": 15.0, "scale": 1.0 },
	"slope along, striding": { "stride": 25.0, "toe": 0.0, "scale": 1.0 },
	"step": { "stride": 0.0, "toe": 0.0, "scale": 1.0 },
	"step, rig scaled 0.01": { "stride": 0.0, "toe": 0.0, "scale": 0.01 },
}


func _init() -> void:
	_run.call_deferred()


func _ground(world: Node3D, origin: Vector3, rotation_degrees: Vector3, size: Vector3) -> void:
	# A box whose top face passes through origin.
	var body := StaticBody3D.new()
	body.position = origin
	body.rotation_degrees = rotation_degrees
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = size
	shape.position = Vector3(0, -size.y / 2.0, 0)
	body.add_child(shape)
	world.add_child(body)


func _scene(world: Node3D, scene: String) -> void:
	if scene.begins_with("slope across"):
		_ground(world, Vector3.ZERO, Vector3(0, 0, 20), Vector3(20, 1, 20))
	elif scene.begins_with("slope along"):
		_ground(world, Vector3.ZERO, Vector3(25, 0, 0), Vector3(20, 1, 20))
	else:
		_ground(world, Vector3.ZERO, Vector3.ZERO, Vector3(20, 1, 20))
		if scene.begins_with("step"):
			_ground(world, Vector3(0.5, 0.2, 0), Vector3.ZERO, Vector3(1, 0.2, 2))


func _character(world: Node3D, scene: String, modifiers: bool) -> Skeleton3D:
	var rig: Dictionary = RIGS[scene]
	var unit: float = 1.0 / rig.scale
	var character := Node3D.new()
	world.add_child(character)
	var skeleton := Skeleton3D.new()
	skeleton.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_PHYSICS
	skeleton.scale = Vector3.ONE * rig.scale
	character.add_child(skeleton)
	var hips := skeleton.add_bone("hips")
	skeleton.set_bone_rest(hips, Transform3D(Basis(), Vector3(0, 1.0, 0) * unit))
	for side in LEGS:
		var thigh := skeleton.add_bone("thigh." + side)
		skeleton.set_bone_parent(thigh, hips)
		skeleton.set_bone_rest(thigh, Transform3D(Basis(), Vector3(LEGS[side], 0, 0) * unit))
		var shin := skeleton.add_bone("shin." + side)
		skeleton.set_bone_parent(shin, thigh)
		skeleton.set_bone_rest(shin, Transform3D(Basis(), Vector3(0, -0.45, 0) * unit))
		var foot := skeleton.add_bone("foot." + side)
		skeleton.set_bone_parent(foot, shin)
		skeleton.set_bone_rest(foot, Transform3D(Basis(), Vector3(0, -0.45, 0) * unit))
	skeleton.reset_bone_poses()
	# The "animation": the left leg forward and the right back, each foot turned back to flat, as at a walk's contact,
	# and turned out (the left towards -x, the right towards +x).
	for side in LEGS:
		var swing := deg_to_rad(rig.stride if side == "L" else -rig.stride)
		var toe := deg_to_rad(-rig.toe if side == "L" else rig.toe)
		skeleton.set_bone_pose_rotation(skeleton.find_bone("thigh." + side), Quaternion(Vector3.RIGHT, -swing))
		skeleton.set_bone_pose_rotation(skeleton.find_bone("foot." + side), Quaternion(Vector3.RIGHT, swing) * Quaternion(Vector3.UP, toe))
	if not modifiers:
		return skeleton
	var placement: SkeletonModifier3D = load("res://foot_placement.gd").new()
	# Typed, like the property: an untyped array literal cannot be assigned to an Array[StringName].
	var feet: Array[StringName] = [&"foot.L", &"foot.R"]
	placement.feet = feet
	placement.ankle_height = ANKLE
	var ik := TwoBoneIK3D.new()
	var align: SkeletonModifier3D = load("res://foot_align.gd").new()
	align.placement = placement
	skeleton.add_child(placement)
	skeleton.add_child(ik)
	skeleton.add_child(align)
	ik.setting_count = LEGS.size()
	var targets: Array[Node3D] = []
	var i := 0
	for side in LEGS:
		var target := Marker3D.new()
		character.add_child(target)
		targets.append(target)
		var pole := Marker3D.new()
		character.add_child(pole)
		pole.position = Vector3(LEGS[side], 0.5, 2.0)
		ik.set_root_bone(i, skeleton.find_bone("thigh." + side))
		ik.set_middle_bone(i, skeleton.find_bone("shin." + side))
		ik.set_end_bone(i, skeleton.find_bone("foot." + side))
		ik.set_target_node(i, ik.get_path_to(target))
		ik.set_pole_node(i, ik.get_path_to(pole))
		i += 1
	placement.targets = targets
	return skeleton


## Each foot's ankle against the ground under it: its height above ankle_height, the sole's tilt off the ground, the
## foot's turn about the ground's normal against the character's forward, and the knee in front of the hip-ankle line.
func _measure(skeleton: Skeleton3D) -> Dictionary:
	var space := skeleton.get_world_3d().direct_space_state
	var result := {}
	for side in LEGS:
		var to_world := skeleton.global_transform
		var ankle := to_world * skeleton.get_bone_global_pose(skeleton.find_bone("foot." + side)).origin
		var hip := to_world * skeleton.get_bone_global_pose(skeleton.find_bone("thigh." + side)).origin
		var knee := to_world * skeleton.get_bone_global_pose(skeleton.find_bone("shin." + side)).origin
		var sole := (to_world.basis * skeleton.get_bone_global_pose(skeleton.find_bone("foot." + side)).basis).orthonormalized()
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(ankle + Vector3.UP * 1.0, ankle + Vector3.DOWN * 2.0))
		var normal: Vector3 = hit.normal
		var ground: Vector3 = hit.position
		var height := (ankle - ground).dot(normal)
		var along := (ankle - hip).normalized()
		var off_line := (knee - hip) - along * (knee - hip).dot(along)
		var forward := (sole.z - normal * sole.z.dot(normal)).normalized()
		var ahead := (Vector3.BACK - normal * Vector3.BACK.dot(normal)).normalized()
		result[side] = {
			"error": height - ANKLE,
			"tilt": rad_to_deg(sole.y.angle_to(normal)),
			"yaw": rad_to_deg(ahead.signed_angle_to(forward, normal)),
			"knee": off_line.z,
		}
	return result


func _stand(scene: String, modifiers: bool) -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	_scene(world, scene)
	var skeleton := _character(world, scene, modifiers)
	var measured := {}
	skeleton.skeleton_updated.connect(func() -> void: measured.merge(_measure(skeleton), true))
	for tick in TICKS:
		await physics_frame
	await process_frame
	# Between frames the modifiers' pose is gone: this reads the animated one (rigging.md's first trap).
	var between := _measure(skeleton)
	if measured.is_empty():
		measured = between
	world.queue_free()
	await process_frame
	return { "in_signal": measured, "between": between }


func _run() -> void:
	for scene in RIGS:
		var placed := await _stand(scene, true)
		var bare := await _stand(scene, false)
		for side in LEGS:
			var got: Dictionary = placed.in_signal[side]
			print("@@foot ", JSON.stringify({
				"scene": scene, "foot": "left" if side == "L" else "right",
				"error": got.error, "tilt": got.tilt, "knee": got.knee,
				"yaw": got.yaw, "toe": -RIGS[scene].toe if side == "L" else RIGS[scene].toe,
				"between": placed.between[side].error, "baseline": bare.in_signal[side].error,
			}))
	quit()
