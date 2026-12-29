extends "res://smoke_base.gd"


func run() -> void:
	var curve := Curve3D.new()
	for i in 6:
		curve.add_point(Vector3(sin(i * 1.3) * 30, i * 1.5, i * 60), Vector3(0, 0, -20), Vector3(0, 0, 20))
	var manager: Node3D = load("res://joins/road_builder.gd").along(curve, 12.0, 2)
	add_child(manager)
	await frames(2)
	var road: Node = manager.get_node("Road")
	var points: int = road.get_roadpoints().size()
	check(points > 20 and road.get_segments().size() == points - 1, "with road_builder.gd every pair of %d points has a piece of road" % points)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var space := manager.get_world_3d().direct_space_state
	var missed := 0
	for i in range(5, int(curve.get_baked_length()) - 5, 5):
		var on := curve.sample_baked(i, true)
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(on + Vector3.UP * 5, on - Vector3.UP * 5))
		missed += int(hit.is_empty() or absf(hit.position.y - on.y) > 0.5)
	check(missed == 0, "the road is under its curve, with collision (%d places without)" % missed)
