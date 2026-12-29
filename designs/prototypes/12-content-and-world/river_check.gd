extends SceneTree
# A sloping channel, a floating box with the kit's buoyancy.gd on FlowingWater, and the current pushing it.
func _init() -> void:
	go.call_deferred()
func go() -> void:
	var w := FlowingWater.new(); w.cells = Vector2i(96, 48); w.cell = Vector2(0.25, 0.25); root.add_child(w)
	var bed := PackedFloat32Array(); var st := PackedFloat32Array()
	for y in 48: for x in 96:
		var wall := 2.0 if y < 6 or y > 41 else 0.0
		bed.append_array([wall, 0.02, 0.0, 0.0])
		var h := 1.0 + (0.6 if x < 24 else 0.0)
		st.append_array([maxf(h - wall, 0.0), 0.0, 0.0, 0.0])
	print("started ", w.begin(bed, st))
	var body := RigidBody3D.new(); body.mass = 200.0; body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM; body.center_of_mass = Vector3(0, -0.35, 0)
	var shape := CollisionShape3D.new(); shape.shape = BoxShape3D.new(); body.add_child(shape)
	var b: Node = load("res://kit/buoyancy.gd").new(); b.waves = w; body.add_child(b); body.position = Vector3(10, 1.4, 6)
	root.add_child(body)
	var slow := 0.0; var total := 0.0; var n := 0
	for i in 240:
		body.apply_central_force((w.current_at(body.position.x, body.position.z) - Vector3(body.linear_velocity.x, 0, body.linear_velocity.z)) * body.mass * 2.0)
		var t := Time.get_ticks_usec(); await physics_frame
		if i % 40 == 0: print("t=%.2f water %.3f box y %.3f x %.2f up %.2f current %s" % [i / 60.0, w.height_at(body.position.x, body.position.z), body.position.y, body.position.x, body.basis.y.y, w.current_at(body.position.x, body.position.z)])
	for size in [Vector2i(64, 32), Vector2i(128, 64), Vector2i(256, 128)]:
		var s := ShallowWater.new(); s.start(size.x, size.y, FlowingWater.SOLVER); var a := PackedFloat32Array(); a.resize(size.x * size.y * 4); s.set_maps(a, a); a.fill(0.5); s.set_water(a)
		var steps := ShallowWater.substeps(Vector2(0.25, 0.25), 1.0 / 60.0, 1.5, 6.0)
		var t := Time.get_ticks_usec()
		for i in 60: s.step(ShallowWater.parameters(Vector2(0.25, 0.25), 1.0 / 60.0 / steps), steps)
		print("%s: %d steps a tick, %.2f ms a tick on software Vulkan" % [size, steps, (Time.get_ticks_usec() - t) / 60000.0]); s.stop()
	quit(0)
