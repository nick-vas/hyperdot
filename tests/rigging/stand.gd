extends SceneTree
# tests/Test-Rigging.ps1's scenes: a two-legged skeleton on four grounds, with foot_placement.gd, TwoBoneIK3D and
# foot_align.gd, then the same with the three off. Prints one @@foot JSON line per foot.

const ANKLE := 0.08
const TICKS := 120
const LEGS := { "L": -0.1, "R": 0.1 }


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
	match scene:
		"flat":
			_ground(world, Vector3.ZERO, Vector3.ZERO, Vector3(20, 1, 20))
		"slope across":
			_ground(world, Vector3.ZERO, Vector3(0, 0, 20), Vector3(20, 1, 20))
		"slope along, striding":
			_ground(world, Vector3.ZERO, Vector3(25, 0, 0), Vector3(20, 1, 20))
		"step":
			_ground(world, Vector3.ZERO, Vector3.ZERO, Vector3(20, 1, 20))
			_ground(world, Vector3(0.5, 0.2, 0), Vector3.ZERO, Vector3(1, 0.2, 2))


func _character(world: Node3D, scene: String, modifiers: bool) -> Skeleton3D:
	var character := Node3D.new()
	world.add_child(character)
	var skeleton := Skeleton3D.new()
	skeleton.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_PHYSICS
	character.add_child(skeleton)
	var hips := skeleton.add_bone("hips")
	skeleton.set_bone_rest(hips, Transform3D(Basis(), Vector3(0, 1.0, 0)))
	var stride := 25.0 if scene == "slope along, striding" else 0.0
	for side in LEGS:
		var thigh := skeleton.add_bone("thigh." + side)
		skeleton.set_bone_parent(thigh, hips)
		skeleton.set_bone_rest(thigh, Transform3D(Basis(), Vector3(LEGS[side], 0, 0)))
		var shin := skeleton.add_bone("shin." + side)
		skeleton.set_bone_parent(shin, thigh)
		skeleton.set_bone_rest(shin, Transform3D(Basis(), Vector3(0, -0.45, 0)))
		var foot := skeleton.add_bone("foot." + side)
		skeleton.set_bone_parent(foot, shin)
		skeleton.set_bone_rest(foot, Transform3D(Basis(), Vector3(0, -0.45, 0)))
	skeleton.reset_bone_poses()
	# The "animation": the left leg forward and the right back, each foot turned back to flat, as at a walk's contact.
	for side in LEGS:
		var swing := deg_to_rad(stride if side == "L" else -stride)
		skeleton.set_bone_pose_rotation(skeleton.find_bone("thigh." + side), Quaternion(Vector3.RIGHT, -swing))
		skeleton.set_bone_pose_rotation(skeleton.find_bone("foot." + side), Quaternion(Vector3.RIGHT, swing))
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


## Each foot's ankle against the ground under it, read when the modifiers' pose is there (skeleton_updated).
func _measure(skeleton: Skeleton3D) -> Dictionary:
	var space := skeleton.get_world_3d().direct_space_state
	var result := {}
	for side in LEGS:
		var to_world := skeleton.global_transform
		var ankle := to_world * skeleton.get_bone_global_pose(skeleton.find_bone("foot." + side)).origin
		var hip := to_world * skeleton.get_bone_global_pose(skeleton.find_bone("thigh." + side)).origin
		var knee := to_world * skeleton.get_bone_global_pose(skeleton.find_bone("shin." + side)).origin
		var sole := to_world.basis * skeleton.get_bone_global_pose(skeleton.find_bone("foot." + side)).basis
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(ankle + Vector3.UP * 1.0, ankle + Vector3.DOWN * 2.0))
		var normal: Vector3 = hit.normal
		var ground: Vector3 = hit.position
		var height := (ankle - ground).dot(normal)
		# How far the knee sits in front of the hip-to-ankle line, along the character's forward (+z, towards the poles).
		var along := (ankle - hip).normalized()
		var off_line := (knee - hip) - along * (knee - hip).dot(along)
		result[side] = {
			"error": height - ANKLE,
			"tilt": rad_to_deg(sole.y.normalized().angle_to(normal)),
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
	if measured.is_empty():
		# With no modifier the skeleton may not emit skeleton_updated: the pose read now is the animated one.
		measured = _measure(skeleton)
	world.queue_free()
	await process_frame
	return measured


func _run() -> void:
	for scene in ["flat", "slope across", "slope along, striding", "step"]:
		var placed := await _stand(scene, true)
		var bare := await _stand(scene, false)
		for side in LEGS:
			print("@@foot ", JSON.stringify({
				"scene": scene, "foot": "left" if side == "L" else "right",
				"error": placed[side].error, "tilt": placed[side].tilt, "knee": placed[side].knee,
				"baseline": bare[side].error,
			}))
	quit()
