## A Road Generator road along a Curve3D. It links the points before the road enters the tree: linked on a live road,
## each new link checks the whole road again.
class_name RoadBuilder
extends RefCounted


## Add the result to the scene, wait a frame, then use it. lanes: 2 is one each way.
static func along(curve: Curve3D, spacing := 12.0, lanes := 2) -> RoadManager:
	var manager := RoadManager.new()
	var road := RoadContainer.new()
	road.name = "Road"
	manager.add_child(road)
	var length := curve.get_baked_length()
	var count := maxi(2, roundi(length / spacing) + 1)
	var directions: Array[RoadPoint.LaneDir] = []
	for i in lanes:
		directions.append(RoadPoint.LaneDir.REVERSE if i < lanes / 2 else RoadPoint.LaneDir.FORWARD)
	for i in count:
		var point := RoadPoint.new()
		point.name = "P%d" % i
		var at := length * i / (count - 1)
		var here := curve.sample_baked(at, true)
		var ahead := curve.sample_baked(minf(at + 0.5, length), true) - curve.sample_baked(maxf(at - 0.5, 0.0), true)
		# A road point faces along +Z.
		point.transform = Transform3D(Basis.looking_at(-ahead, Vector3.UP), here)
		point.traffic_dir = directions
		point.prior_mag = length / (count - 1) / 3.0
		point.next_mag = point.prior_mag
		if i > 0:
			point.prior_pt_init = NodePath("../P%d" % (i - 1))
		if i < count - 1:
			point.next_pt_init = NodePath("../P%d" % (i + 1))
		road.add_child(point)
	return manager
