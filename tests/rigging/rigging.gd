extends SceneTree
# tests/Test-Rigging.ps1's checks of what .agents/skills/animation/rigging.md and game-juice say Godot 4.8 does, measured:
# the classes named exist, spring bones lag a teleport unless reset() is called, LookAtModifier3D's limit is the whole
# range, a ragdoll falls and influence 0 gives the animated pose back, a blend-shape track drives its shape, and each
# Tween transition's ease-out curve. Reads names.txt (one class per line, written by the test); prints @@ JSON lines.

func _init() -> void:
	_run.call_deferred()


func _chain(skeleton: Skeleton3D, prefix: String, count: int, first: Vector3, step: Vector3) -> Array[int]:
	var ids: Array[int] = []
	var parent := -1
	for i in count:
		var bone := skeleton.add_bone("%s%d" % [prefix, i])
		if parent >= 0:
			skeleton.set_bone_parent(bone, parent)
		skeleton.set_bone_rest(bone, Transform3D(Basis(), first if i == 0 else step))
		ids.append(bone)
		parent = bone
	skeleton.reset_bone_poses()
	return ids


func _report(key: String, value: Variant) -> void:
	print("@@", JSON.stringify({ "key": key, "value": value }))


func _classes() -> void:
	var missing: Array[String] = []
	var names := FileAccess.get_file_as_string("res://names.txt").split("\n", false)
	for name in names:
		if not ClassDB.class_exists(name.strip_edges()):
			missing.append(name.strip_edges())
	_report("classes", { "checked": names.size(), "missing": missing })


## A tail of four bones; the skeleton jumps 1 m sideways. Returns the tip's largest distance from where it should be.
func _spring(reset: bool) -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var skeleton := Skeleton3D.new()
	world.add_child(skeleton)
	var ids := _chain(skeleton, "tail", 4, Vector3.ZERO, Vector3(0, 0, -0.2))
	var spring := SpringBoneSimulator3D.new()
	skeleton.add_child(spring)
	spring.setting_count = 1
	spring.set_root_bone(0, ids[0])
	spring.set_end_bone(0, ids[3])
	var tip := { "p": Vector3.ZERO }
	skeleton.skeleton_updated.connect(func() -> void: tip.p = skeleton.global_transform * skeleton.get_bone_global_pose(ids[3]).origin)
	for i in 30:
		await process_frame
	skeleton.global_position += Vector3(1, 0, 0)
	if reset:
		spring.reset()
	var worst := 0.0
	# Settled: the first frame after the last one more than 5 mm off, so a spring swinging through its place does not count.
	var settled := 0
	for i in 240:
		await process_frame
		var lag: float = (tip.p - Vector3(1, 0, -0.6)).length()
		worst = maxf(worst, lag)
		if lag >= 0.005:
			settled = i + 1
	var result := { "lag": worst, "settled": settled, "stiffness": spring.get_stiffness(0), "drag": spring.get_drag(0) }
	world.queue_free()
	await process_frame
	return result


## A neck and head; the target circles the head. Returns the head's yaw for each target angle.
func _look() -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var skeleton := Skeleton3D.new()
	world.add_child(skeleton)
	var ids := _chain(skeleton, "neck", 2, Vector3(0, 1.5, 0), Vector3(0, 0.2, 0))
	var target := Marker3D.new()
	world.add_child(target)
	var look := LookAtModifier3D.new()
	skeleton.add_child(look)
	look.bone = ids[1]
	look.target_node = look.get_path_to(target)
	look.forward_axis = SkeletonModifier3D.BONE_AXIS_PLUS_Z
	look.duration = 0.0
	look.use_angle_limitation = true
	look.primary_limit_angle = deg_to_rad(120)
	var head := { "b": Basis() }
	skeleton.skeleton_updated.connect(func() -> void: head.b = skeleton.global_basis * skeleton.get_bone_global_pose(ids[1]).basis)
	var yaw := {}
	for degrees in [30, 50, 80, 150]:
		target.position = Vector3(0, 1.7, 0) + Vector3(sin(deg_to_rad(degrees)), 0, cos(deg_to_rad(degrees))) * 2.0
		for i in 5:
			await process_frame
		var forward: Vector3 = head.b.z
		yaw[str(degrees)] = rad_to_deg(atan2(forward.x, forward.z))
	world.queue_free()
	await process_frame
	return yaw


## A pole of three bones standing on the floor, pushed over as a ragdoll; then influence 0.5 and 0.
func _ragdoll() -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var ground := StaticBody3D.new()
	var plane := CollisionShape3D.new()
	plane.shape = WorldBoundaryShape3D.new()
	ground.add_child(plane)
	world.add_child(ground)
	var skeleton := Skeleton3D.new()
	world.add_child(skeleton)
	var ids := _chain(skeleton, "pole", 3, Vector3(0, 0.1, 0), Vector3(0, 0.5, 0))
	var simulator := PhysicalBoneSimulator3D.new()
	skeleton.add_child(simulator)
	for i in ids.size():
		var bone := PhysicalBone3D.new()
		bone.bone_name = "pole%d" % i
		bone.joint_type = PhysicalBone3D.JOINT_TYPE_PIN if i > 0 else PhysicalBone3D.JOINT_TYPE_NONE
		var shape := CollisionShape3D.new()
		shape.shape = CapsuleShape3D.new()
		shape.shape.radius = 0.05
		shape.shape.height = 0.5
		shape.position = Vector3(0, 0.25, 0)
		bone.add_child(shape)
		simulator.add_child(bone)
	var top := { "y": 0.0 }
	skeleton.skeleton_updated.connect(func() -> void: top.y = (skeleton.global_transform * skeleton.get_bone_global_pose(ids[2]).origin).y)
	for i in 10:
		await physics_frame
	var standing: float = top.y
	simulator.physical_bones_start_simulation()
	for bone in simulator.get_children():
		if bone is PhysicalBone3D:
			bone.apply_central_impulse(Vector3(0.5, 0, 0))
	for i in 120:
		await physics_frame
	var fallen: float = top.y
	simulator.influence = 0.5
	for i in 3:
		await physics_frame
	var half: float = top.y
	simulator.influence = 0.0
	for i in 3:
		await physics_frame
	var back: float = top.y
	simulator.physical_bones_stop_simulation()
	world.queue_free()
	await process_frame
	return { "standing": standing, "fallen": fallen, "half": half, "back": back }


func _blend_shape() -> float:
	var mesh := ArrayMesh.new()
	mesh.add_blend_shape("smile")
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0)])
	var smile := PackedVector3Array([Vector3(0, 0, 0), Vector3(1, 0.2, 0), Vector3(0, 1, 0)])
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [[smile, null, null]])
	var world := Node3D.new()
	root.add_child(world)
	var face := MeshInstance3D.new()
	face.name = "Face"
	face.mesh = mesh
	world.add_child(face)
	var player := AnimationPlayer.new()
	world.add_child(player)
	var animation := Animation.new()
	animation.length = 1.0
	var track := animation.add_track(Animation.TYPE_BLEND_SHAPE)
	animation.track_set_path(track, "Face:smile")
	animation.blend_shape_track_insert_key(track, 0.0, 0.0)
	animation.blend_shape_track_insert_key(track, 1.0, 1.0)
	var library := AnimationLibrary.new()
	library.add_animation("smile", animation)
	player.add_animation_library("", library)
	player.play("smile")
	player.seek(0.25, true)
	var value := face.get_blend_shape_value(face.find_blend_shape_by_name("smile"))
	world.queue_free()
	await process_frame
	return value


func _easing() -> Dictionary:
	var curves := {}
	for name in ["LINEAR", "SINE", "QUAD", "CUBIC", "QUART", "QUINT", "EXPO", "CIRC", "BACK", "ELASTIC", "BOUNCE", "SPRING"]:
		var trans := ClassDB.class_get_integer_constant("Tween", "TRANS_" + name)
		var peak := -INF
		var half := 0.0
		var ninety := -1.0
		for i in 1001:
			var x := i / 1000.0
			var v: float = Tween.interpolate_value(0.0, 1.0, x, 1.0, trans, Tween.EASE_OUT)
			peak = maxf(peak, v)
			if i == 500:
				half = v
			if ninety < 0.0 and v >= 0.9:
				ninety = x
		curves["TRANS_" + name] = { "half": half, "ninety": ninety, "peak": peak }
	return curves


func _run() -> void:
	_classes()
	_report("spring", await _spring(false))
	_report("spring_reset", await _spring(true))
	_report("look", await _look())
	_report("ragdoll", await _ragdoll())
	_report("blend_shape", await _blend_shape())
	_report("easing", _easing())
	quit()
