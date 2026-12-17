## Foot alignment (#415), the third modifier after FootPlacement and TwoBoneIK3D (see foot_placement.gd): the IK bent
## the leg and turned the foot with the shin, so this gives each foot back its animated rotation, tilted from up onto
## the ground's normal. It works with any rig's bone axes, because it tilts the animated rotation instead of pointing
## one axis of the foot bone.
class_name FootAlign
extends SkeletonModifier3D

@export var placement: FootPlacement


func _process_modification_with_delta(_delta: float) -> void:
	var skeleton := get_skeleton()
	if skeleton == null or placement == null or placement.animated.size() != placement.feet.size():
		return
	var to_local := skeleton.global_basis.inverse()
	var up := (to_local * Vector3.UP).normalized()
	for i in placement.feet.size():
		var bone := skeleton.find_bone(placement.feet[i])
		var pose := skeleton.get_bone_global_pose(bone)
		var normal := (to_local * placement.normals[i]).normalized()
		pose.basis = Basis(Quaternion(up, normal)) * placement.animated[i]
		skeleton.set_bone_global_pose(bone, pose)
