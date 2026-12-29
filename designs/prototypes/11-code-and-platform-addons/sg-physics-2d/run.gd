extends SceneTree
func _init() -> void: go()
func go() -> void:
	await process_frame
	var inputs := []
	for t in 600: inputs.append([1, 2, 0, -2, -1][(t / 17) % 5])
	for fault in ["", "no_velocity", "no_sync"]:
		for depth in [1, 7]:
			var holder := Node.new(); root.add_child(holder)
			var sim := SgSim.new(holder, 60); sim.fault = fault
			var t0 := Time.get_ticks_msec()
			var why := SyncTest.run(sim, inputs, depth)
			print("@@ fault '%s' depth %d: %s  (%d ms, %d hits)" % [fault, depth, why if why else "same", Time.get_ticks_msec() - t0, sim.hits])
			holder.free()
	quit()
