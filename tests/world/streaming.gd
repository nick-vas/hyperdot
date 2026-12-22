extends SceneTree
# The chunk streamer (#418, ci/godot/templates/world/chunk_streamer.gd), headless at a fixed 60 frames a second. Run by
# tests/Test-World.ps1:
#   godot --headless --fixed-fps 60 --path <dir> -s res://streaming.gd
# It saves small chunk scenes (res://chunks/chunk_<x>_<z>.tscn, x -3 to 12, z -3 to 3, (5, 1) left out) and moves a target
# over them, 32 m chunks, load_radius 1, unload_radius 2, one chunk added a frame:
#   settle      the target at rest in chunk (0, 0): which chunks load, and over how many frames
#               (setup_done: false at first and without a target, true once all are there)
#   step        into chunk (1, 0): what loads and what stays
#   border      back and forth across the border of chunks 1 and 2, 40 times: loads and frees after the first crossing
#   flight      to chunk (10, 0) at 40 m/s: the most chunks loaded at once, what is loaded at the end, the gap left out
#   sync        threaded off: how many chunks are there after one frame
#   origin      origin_shift_distance 100, the target moved to x 150: the shift, where the target, a node of the
#               floating_origin group and a chunk end up, and the target's position in the world; then a camera (the
#               target) under a player in the floating_origin group: both moved once
#   freed       a loaded chunk freed by other code loads again; the target freed stops the streamer without errors
#   precision   float32 (Vector3) positions: 1 mm added at 1, 10 and 100 km, and 5 mm at 100 km
#   roads       road_ribbon.gd, 6 m wide: on a straight 100 m curve (sections, width, v at the end, which way its faces
#               face by Godot's own winding), on a bend (width and how far the centre strays from the curve), trimmed
#               5 m at each end, and trimmed to less than a step
#   layers      a data layer (a Node3D with a StaticBody3D): what a ray down hits with the layer shown, hidden, and
#               with process_mode disabled
#   names       the classes, properties and defaults the world skill quotes
# Prints one line, "STREAMING <json>".

const SIZE := 32.0

var report := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute("res://chunks")
	for z in range(-3, 4):
		for x in range(-3, 13):
			if Vector2i(x, z) == Vector2i(5, 1):
				continue
			var chunk := Node3D.new()
			chunk.name = "Chunk_%d_%d" % [x, z]
			var packed := PackedScene.new()
			packed.pack(chunk)
			ResourceSaver.save(packed, "res://chunks/chunk_%d_%d.tscn" % [x, z])
			chunk.free()
	report["settle"] = await _settle()
	report["sync"] = await _sync()
	report["origin"] = await _origin()
	report["nested"] = await _nested()
	report["freed"] = await _freed()
	report["precision"] = _precision()
	report["roads"] = _roads()
	report["layers"] = await _layers()
	report["names"] = _names()
	print("STREAMING " + JSON.stringify(report))
	quit()


func _streamer(target: Node3D) -> ChunkStreamer:
	var streamer: ChunkStreamer = load("res://chunk_streamer.gd").new()
	streamer.target = target
	streamer.chunk_size = SIZE
	streamer.chunk_path = "res://chunks/chunk_%d_%d.tscn"
	streamer.load_radius = 1
	streamer.unload_radius = 2
	return streamer


func _coords(streamer: ChunkStreamer) -> Array:
	var out := []
	for coord in streamer.loaded:
		out.append([coord.x, coord.y])
	out.sort()
	return out


# Frames until nothing is pending or waiting to be added (at least 3, so the first _process has run; at most 600).
func _wait_settled(streamer: ChunkStreamer) -> int:
	var frames := 0
	while frames < 600:
		await process_frame
		frames += 1
		if frames >= 3 and streamer.waiting() == 0:
			break
	return frames


func _settle() -> Dictionary:
	var out := {}
	var target := Node3D.new()
	target.position = Vector3(16.0, 0.0, 16.0)
	root.add_child(target)
	var streamer := _streamer(target)
	var events := {"loaded": 0, "unloaded": 0}
	streamer.chunk_loaded.connect(func(_c: Vector2i, _n: Node) -> void: events.loaded += 1)
	streamer.chunk_unloaded.connect(func(_c: Vector2i) -> void: events.unloaded += 1)
	root.add_child(streamer)
	var done := [streamer.setup_done()]
	var first_frame := []
	streamer.chunk_loaded.connect(func(c: Vector2i, _n: Node) -> void:
		if first_frame.is_empty():
			first_frame.append([c.x, c.y]), CONNECT_ONE_SHOT)
	var per_frame := 0
	var frames := 0
	while frames < 600:
		var before: int = events.loaded
		await process_frame
		frames += 1
		per_frame = maxi(per_frame, events.loaded - before)
		if streamer.loaded.size() == 9 and streamer.waiting() == 0:
			break
	done.append(streamer.setup_done())
	streamer.target = null
	done.append(streamer.setup_done())
	streamer.target = target
	out["settle"] = {"loaded": _coords(streamer), "first": first_frame, "most_per_frame": per_frame, "setup_done": done}

	target.position = Vector3(48.0, 0.0, 16.0)
	await _wait_settled(streamer)
	out["step"] = {"loaded": _coords(streamer), "loads": events.loaded, "frees": events.unloaded}

	# The border of chunks 1 and 2 is x = 64: once across, then 40 times back and forth.
	target.position = Vector3(65.0, 0.0, 16.0)
	await _wait_settled(streamer)
	var loads: int = events.loaded
	var frees: int = events.unloaded
	for i in 40:
		target.position.x = 63.0 if i % 2 == 0 else 65.0
		await process_frame
		await process_frame
	await _wait_settled(streamer)
	out["border"] = {"loads": events.loaded - loads, "frees": events.unloaded - frees, "loaded": streamer.loaded.size()}

	var most := 0
	while target.position.x < 10.0 * SIZE + 16.0:
		target.position.x = minf(target.position.x + 40.0 / 60.0, 10.0 * SIZE + 16.0)
		await process_frame
		most = maxi(most, streamer.loaded.size())
	await _wait_settled(streamer)
	var gap_loaded := false
	streamer.target = target
	target.position = Vector3(5.0 * SIZE + 16.0, 0.0, 16.0)
	await _wait_settled(streamer)
	gap_loaded = streamer.loaded.has(Vector2i(5, 1))
	target.position = Vector3(10.0 * SIZE + 16.0, 0.0, 16.0)
	await _wait_settled(streamer)
	var far := 0
	for coord in streamer.loaded:
		far = maxi(far, ChunkStreamer._distance(coord, Vector2i(10, 0)))
	out["flight"] = {"most": most, "loaded": streamer.loaded.size(), "farthest": far, "gap_loaded": gap_loaded,
		"has_3x3": _has_square(streamer, Vector2i(10, 0))}
	streamer.free()
	target.free()
	return out


func _has_square(streamer: ChunkStreamer, centre: Vector2i) -> bool:
	for z in range(-1, 2):
		for x in range(-1, 2):
			if not streamer.loaded.has(centre + Vector2i(x, z)):
				return false
	return true


func _sync() -> Dictionary:
	var target := Node3D.new()
	target.position = Vector3(16.0, 0.0, 16.0)
	root.add_child(target)
	var streamer := _streamer(target)
	streamer.threaded = false
	root.add_child(streamer)
	await process_frame
	var out := {"after_one_frame": streamer.loaded.size()}
	streamer.free()
	target.free()
	return out


func _origin() -> Dictionary:
	var target := Node3D.new()
	target.position = Vector3(16.0, 0.0, 16.0)
	root.add_child(target)
	var other := Node3D.new()
	other.position = Vector3(200.0, 0.0, 0.0)
	other.add_to_group(&"floating_origin")
	root.add_child(other)
	var streamer := _streamer(target)
	streamer.origin_shift_distance = 100.0
	var shifts := []
	streamer.origin_shifted.connect(func(shift: Vector3) -> void: shifts.append(shift.x))
	root.add_child(streamer)
	await _wait_settled(streamer)
	target.position = Vector3(150.0, 0.0, 16.0)
	await process_frame
	await _wait_settled(streamer)
	var chunk: Node3D = streamer.loaded.get(Vector2i(4, 0))
	var out := {"shifts": shifts, "offset": streamer.origin_offset.x, "target": target.position.x,
		"target_world": streamer.target_world_position().x, "other": other.position.x,
		"centre": [streamer.chunk_of(streamer.target_world_position()).x, streamer.chunk_of(streamer.target_world_position()).y],
		"chunk_4_0": chunk.global_position.x if chunk != null else null}
	streamer.free()
	target.free()
	other.free()
	return out


# A Vector3 holds 32-bit floats: what 1 mm added does to a position 1, 10 and 100 km out.
func _precision() -> Dictionary:
	var out := {}
	for km in [1, 10, 100]:
		var at := Vector3(km * 1000.0, 0.0, 0.0)
		var moved := at + Vector3(0.001, 0.0, 0.0)
		out[str(km)] = snappedf((moved.x - at.x) * 1000.0, 0.001)
	# 5 mm at 100 km: the step a position moves in there.
	var far := Vector3(100000.0, 0.0, 0.0)
	out["100_5mm"] = snappedf(((far + Vector3(0.005, 0.0, 0.0)).x - far.x) * 1000.0, 0.001)
	return out


func _ribbon(mesh: ArrayMesh) -> Dictionary:
	if mesh.get_surface_count() == 0:
		return {"surfaces": 0}
	var arrays := mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var widths := []
	for i in range(0, vertices.size(), 2):
		widths.append((vertices[i + 1] - vertices[i]).length())
	return {"surfaces": 1, "sections": vertices.size() / 2, "width_min": snappedf(widths.min(), 0.001),
		"width_max": snappedf(widths.max(), 0.001), "v_end": snappedf(uvs[uvs.size() - 1].y, 0.001),
		"first": vertices[0].lerp(vertices[1], 0.5), "last": vertices[vertices.size() - 2].lerp(vertices[vertices.size() - 1], 0.5)}


func _roads() -> Dictionary:
	var ribbon: GDScript = load("res://road_ribbon.gd")
	var straight := Curve3D.new()
	straight.add_point(Vector3.ZERO)
	straight.add_point(Vector3(0.0, 0.0, -100.0))
	var mesh: ArrayMesh = ribbon.build(straight, 6.0)
	var out := {"straight": _ribbon(mesh)}
	# Godot's own normals from the triangles' winding: up when the top is the front face.
	var tool := SurfaceTool.new()
	tool.create_from(mesh, 0)
	tool.generate_normals()
	var generated: PackedVector3Array = tool.commit().surface_get_arrays(0)[Mesh.ARRAY_NORMAL]
	var down := 0
	for n in generated:
		if n.dot(Vector3.UP) < 0.99:
			down += 1
	out["straight"]["normals_not_up"] = down
	out["straight"].erase("first")
	out["straight"].erase("last")
	var bend := Curve3D.new()
	bend.add_point(Vector3.ZERO, Vector3.ZERO, Vector3(0.0, 0.0, -20.0))
	bend.add_point(Vector3(40.0, 0.0, -40.0), Vector3(-20.0, 0.0, 0.0), Vector3.ZERO)
	var bent: ArrayMesh = ribbon.build(bend, 6.0, 0.5)
	var bent_arrays := bent.surface_get_arrays(0)
	var bent_vertices: PackedVector3Array = bent_arrays[Mesh.ARRAY_VERTEX]
	var stray := 0.0
	for i in range(0, bent_vertices.size(), 2):
		var middle := bent_vertices[i].lerp(bent_vertices[i + 1], 0.5)
		stray = maxf(stray, middle.distance_to(bend.get_closest_point(middle)))
	out["bend"] = _ribbon(bent)
	out["bend"]["length"] = snappedf(bend.get_baked_length(), 0.01)
	out["bend"]["stray"] = snappedf(stray, 0.001)
	out["bend"].erase("first")
	out["bend"].erase("last")
	var trimmed := _ribbon(ribbon.build(straight, 6.0, 1.0, 4.0, 5.0, 5.0))
	trimmed["first_z"] = snappedf(trimmed.first.z, 0.001)
	trimmed["last_z"] = snappedf(trimmed.last.z, 0.001)
	trimmed.erase("first")
	trimmed.erase("last")
	out["trimmed"] = trimmed
	out["too_short"] = _ribbon(ribbon.build(straight, 6.0, 1.0, 4.0, 49.6, 50.0))
	return out


func _layers() -> Dictionary:
	var layer := Node3D.new()
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4.0, 1.0, 4.0)
	shape.shape = box
	body.add_child(shape)
	layer.add_child(body)
	var world := Node3D.new()
	world.add_child(layer)
	root.add_child(world)
	var out := {"disable_mode": body.disable_mode}
	for state in ["shown", "hidden", "disabled", "enabled_again"]:
		layer.visible = state != "hidden"
		layer.process_mode = Node.PROCESS_MODE_DISABLED if state == "disabled" else Node.PROCESS_MODE_INHERIT
		await physics_frame
		await physics_frame
		var query := PhysicsRayQueryParameters3D.create(Vector3(0.0, 5.0, 0.0), Vector3(0.0, -5.0, 0.0))
		out[state] = not world.get_world_3d().direct_space_state.intersect_ray(query).is_empty()
	world.free()
	return out


func _names() -> Dictionary:
	var wanted := {"ResourceLoader": [], "Path3D": ["curve"], "Curve3D": ["bake_interval", "up_vector_enabled"],
		"PathFollow3D": ["progress", "rotation_mode", "loop"],
		"CSGPolygon3D": ["mode", "path_node", "path_interval_type", "path_interval", "path_rotation", "path_joined", "path_local", "path_u_distance"],
		"GridMap": ["mesh_library", "cell_size", "cell_octant_size"], "MeshLibrary": [], "VisibleOnScreenNotifier3D": [],
		"CollisionObject3D": ["disable_mode"], "GeometryInstance3D": ["visibility_range_end"]}
	var missing := []
	for cls in wanted:
		if not ClassDB.class_exists(cls):
			missing.append(cls)
			continue
		var properties := []
		for p in ClassDB.class_get_property_list(cls):
			properties.append(p.name)
		for p in wanted[cls]:
			if not properties.has(p):
				missing.append("%s.%s" % [cls, p])
	for method in ["load_threaded_request", "load_threaded_get_status", "load_threaded_get"]:
		if not ClassDB.class_has_method("ResourceLoader", method):
			missing.append("ResourceLoader." + method)
	for method in [["Curve3D", "sample_baked_with_rotation"], ["Curve3D", "sample_baked"], ["CSGShape3D", "bake_static_mesh"], ["CSGShape3D", "bake_collision_shape"]]:
		if not ClassDB.class_has_method(method[0], method[1]):
			missing.append("%s.%s" % method)
	var curve := Curve3D.new()
	var grid := GridMap.new()
	var polygon := CSGPolygon3D.new()
	var out := {"missing": missing, "bake_interval": curve.bake_interval, "cell_size": [grid.cell_size.x, grid.cell_size.y, grid.cell_size.z],
		"path_interval": polygon.path_interval, "path_interval_type": polygon.path_interval_type, "mode_path": CSGPolygon3D.MODE_PATH}
	grid.free()
	polygon.free()
	return out

func _nested() -> Dictionary:
	var player := Node3D.new()
	player.position = Vector3(16.0, 0.0, 16.0)
	player.add_to_group(&"floating_origin")
	root.add_child(player)
	var camera := Node3D.new()
	camera.position = Vector3(0.0, 2.0, 0.0)
	player.add_child(camera)
	var streamer := _streamer(camera)
	streamer.origin_shift_distance = 100.0
	root.add_child(streamer)
	await _wait_settled(streamer)
	player.position = Vector3(150.0, 0.0, 16.0)
	await process_frame
	await _wait_settled(streamer)
	var out := {"player": player.position.x, "camera": camera.global_position.x, "camera_local": camera.position.x,
		"camera_world": streamer.target_world_position().x}
	streamer.free()
	player.free()
	return out


func _freed() -> Dictionary:
	var target := Node3D.new()
	target.position = Vector3(16.0, 0.0, 16.0)
	root.add_child(target)
	var streamer := _streamer(target)
	root.add_child(streamer)
	await _wait_settled(streamer)
	streamer.loaded[Vector2i(1, 0)].free()
	for i in 5:
		await process_frame
	await _wait_settled(streamer)
	var chunk: Node = streamer.loaded.get(Vector2i(1, 0))
	var out := {"reloaded": chunk != null and is_instance_valid(chunk), "loaded": streamer.loaded.size()}
	target.free()
	for i in 5:
		await process_frame
	out["after_target_freed"] = streamer.loaded.size()
	streamer.free()
	return out