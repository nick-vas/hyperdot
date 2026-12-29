extends Node
# The points are linked before the road enters the tree, as docs/addons.md says; on a live road each link rebuilds it.
func _ready() -> void:
	var manager := RoadManager.new()
	var road := RoadContainer.new()
	manager.add_child(road)
	for i in 5:
		var point := RoadPoint.new()
		point.name = "P%d" % i
		point.position = Vector3(0, 0, i * 20)
		if i > 0: point.prior_pt_init = NodePath("../P%d" % (i - 1))
		if i < 4: point.next_pt_init = NodePath("../P%d" % (i + 1))
		road.add_child(point)
	add_child(manager)
	await get_tree().process_frame
	await get_tree().process_frame
	var pieces := road.get_segments().size()
	print("[smoke] %s 5 linked points make 4 pieces of road (%d)" % ["ok" if pieces == 4 else "fail", pieces])
	print("[smoke] done")
	get_tree().quit()
