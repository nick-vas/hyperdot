extends SceneTree
func _init() -> void: go.call_deferred()
func go() -> void:
	for n in [50, 200, 400]:
		var c := Curve3D.new()
		for i in 12: c.add_point(Vector3(sin(i * 1.1) * 60, sin(i) * 6, i * n * 12.0 / 11.0 * 0.9), Vector3(0, 0, -n * 0.3), Vector3(0, 0, n * 0.3))
		var t := Time.get_ticks_msec()
		var m := RoadBuilder.along(c, 12.0); root.add_child(m); await process_frame; await process_frame
		print("%d m, %d points, %d segments: %d ms" % [c.get_baked_length(), m.get_node("Road").get_roadpoints().size(), m.get_node("Road").get_segments().size(), Time.get_ticks_msec() - t])
		m.queue_free(); await process_frame
	var c2 := Curve3D.new()
	for i in 12: c2.add_point(Vector3(sin(i * 1.1) * 60, 0, i * 200), Vector3(0, 0, -60), Vector3(0, 0, 60))
	var t2 := Time.get_ticks_usec(); RoadRibbon.build(c2, 7.0, 1.0); print("kit RoadRibbon %d m: %.1f ms" % [c2.get_baked_length(), (Time.get_ticks_usec() - t2) / 1000.0])
	quit()
