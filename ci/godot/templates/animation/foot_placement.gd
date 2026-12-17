## Foot placement (#415), first of three modifiers under a character's Skeleton3D, in this order:
##   FootPlacement  casts a ray under each animated foot, moves that leg's IK target onto the ground and lowers the hips
##                  so the foot that has to reach down can;
##   TwoBoneIK3D    one setting per leg (thigh, shin, foot), each with this node's target and a pole in front of the knee;
##   FootAlign      (foot_align.gd) turns each foot to the ground's slope.
## Copied from the kit's templates/animation; FootPlacement.cs and FootAlign.cs are the C# twins. tests/Test-Rigging.ps1
## stands a two-legged skeleton on flat ground, slopes across and along, and a step, and checks each ankle ends within
## 5 mm of its place above the ground with the sole flat on it, and each knee bent forward.
##
## Modifiers run in tree order after the AnimationMixer, each on the pose the previous one left. Their result is not kept:
## outside Skeleton3D.skeleton_updated, get_bone_global_pose returns the pose without them. Set the skeleton's
## modifier_callback_mode_process to Physics, so the rays are cast in the physics step. Turn this node, the IK and
## FootAlign off together (active, or influence 0) while the character is in the air.
class_name FootPlacement
extends SkeletonModifier3D

## The foot bones (the ankle joint), one per leg.
@export var feet: Array[StringName] = [&"foot.L", &"foot.R"]
## One IK target per foot, in the same order: the Node3D each TwoBoneIK3D setting's target_node points at.
@export var targets: Array[Node3D] = []
## The bone the whole body hangs from; lowered so a leg can reach a foot placed below where it was animated.
@export var hips: StringName = &"hips"
## How high the ankle joint sits above the sole, measured on the rig standing on flat ground.
@export var ankle_height := 0.08
## How far above and below the animated foot the ray looks for ground: a step up or down further than this is left as
## animated.
@export var reach_up := 0.5
@export var reach_down := 0.6
## The physics layers that count as ground.
@export_flags_3d_physics var ground_mask := 1
## How fast the hips follow (per second; 0 snaps). Snapping pops on every step; 10 to 15 settles in about 0.2 s.
@export var hips_speed := 12.0
## The share of the leg's length a placed foot may be from its hip: below 1, so the knee never locks straight, where
## a two-bone solver snaps between bent and straight.
@export_range(0.9, 1.0) var reach := 0.995

## The ground normal under each foot in this frame (world space), for FootAlign; up where a ray found nothing.
var normals: Array[Vector3] = []
## Each foot's animated rotation in the skeleton's space, before the IK bent the leg, for FootAlign.
var animated: Array[Basis] = []
var _drop := 0.0


func _process_modification_with_delta(delta: float) -> void:
	var skeleton := get_skeleton()
	if skeleton == null or targets.size() != feet.size():
		return
	var space := skeleton.get_world_3d().direct_space_state
	var to_world := skeleton.global_transform
	var up := Vector3.UP
	normals.resize(feet.size())
	animated.resize(feet.size())
	var places: Array[Vector3] = []
	var drop := 0.0
	for i in feet.size():
		var foot_bone := skeleton.find_bone(feet[i])
		var shin_bone := skeleton.get_bone_parent(foot_bone)
		var thigh_bone := skeleton.get_bone_parent(shin_bone)
		var pose := skeleton.get_bone_global_pose(foot_bone)
		animated[i] = pose.basis
		var foot := to_world * pose.origin
		var query := PhysicsRayQueryParameters3D.create(foot + up * reach_up, foot - up * reach_down, ground_mask)
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			normals[i] = up
			places.append(foot)
			continue
		var normal: Vector3 = hit.normal
		normals[i] = normal
		# The ankle sits ankle_height above the sole, along the slope's normal once the foot lies flat on it.
		var place: Vector3 = hit.position + normal * ankle_height
		places.append(place)
		# Lower the hips by d until the place is within reach of the hip: |place - (hip - up * d)| <= length, the
		# smaller root of d^2 + 2 d (v.up) + |v|^2 - length^2 = 0 with v = place - hip. Measured from the hip, not as
		# the foot's own drop, because on a slope the ankle also moves sideways along the ground's normal.
		var hip := to_world * skeleton.get_bone_global_pose(thigh_bone).origin
		# In world units, like v: an imported rig often carries a scale (0.01 on a Mixamo armature).
		var length := reach * ((to_world.basis * skeleton.get_bone_rest(shin_bone).origin).length()
			+ (to_world.basis * skeleton.get_bone_rest(foot_bone).origin).length())
		var v := place - hip
		var b := v.dot(up)
		var c := v.length_squared() - length * length
		if c > 0.0 and b * b - c >= 0.0:
			drop = minf(drop, b + sqrt(b * b - c))
	# Only ever down: a foot placed higher than animated is reached by bending the knee more.
	_drop = drop if hips_speed <= 0.0 else lerpf(_drop, drop, 1.0 - exp(-hips_speed * delta))
	var hips_bone := skeleton.find_bone(hips)
	if hips_bone >= 0:
		var hips_pose := skeleton.get_bone_global_pose(hips_bone)
		hips_pose.origin += to_world.basis.inverse() * (up * _drop)
		skeleton.set_bone_global_pose(hips_bone, hips_pose)
	for i in feet.size():
		targets[i].global_position = places[i]
