extends SceneTree
# Measures the asset-pipeline skill's geometry section (#410) in Godot 4.8 with a renderer (run under a display):
# hlod.tscn's detail and proxy swapped by visibility ranges, going out and coming back, with fade off and on, and the
# same through visibility_parent; MeshInstance3D nodes against one MultiMesh (objects, draw calls, render CPU time);
# impostor.gd's bake, quad and swap against the model it stands for; LODs generated at run time; and the names the
# skill quotes. Prints one GEOMETRY line of JSON for tests/Test-Geometry.ps1.

var camera: Camera3D


func _info(what: int) -> int:
	return RenderingServer.get_rendering_info(what)


func _settle() -> void:
	for i in 3:
		await process_frame


func _objects() -> int:
	await _settle()
	return _info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)


# Objects and triangles drawn with the building at each distance in turn, out to 56 m and back. The four details are
# boxes of 12 triangles (48 together), the proxy one of 20.
func _walk(building: Node3D) -> Array:
	var seen := []
	for z in [10, 47, 50, 53, 56, 53, 50, 47, 44, 10]:
		building.position = Vector3(0, -3, -z)
		var objects := await _objects()
		seen.append([z, objects, _info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)])
	return seen


func _hlod(world: Node3D) -> Dictionary:
	var out := {}
	var building := (load("res://hlod.tscn") as PackedScene).instantiate() as Node3D
	world.add_child(building)
	# As saved: the details follow the proxy (visibility_parent), with the fade off.
	out["parent"] = await _walk(building)
	# The proxy fading its dependencies: both drawn, cross-fading, across the margin.
	var proxy := building.get_node("Proxy") as GeometryInstance3D
	proxy.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DEPENDENCIES
	out["dependencies"] = await _walk(building)
	proxy.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	# visibility_parent cleared at run time: the former parent then draws at every distance (Godot 4.8).
	for child in building.get_children():
		if child != proxy:
			(child as GeometryInstance3D).visibility_parent = NodePath()
	out["cleared"] = await _walk(building)
	building.free()
	# Each detail with its own range ending where the proxy's begins, set before it enters the tree: each measures its
	# own distance, so the parts switch one by one.
	building = (load("res://hlod.tscn") as PackedScene).instantiate() as Node3D
	for child in building.get_children():
		var part := child as GeometryInstance3D
		if part.name != "Proxy":
			part.visibility_parent = NodePath()
			part.visibility_range_end = 50.0
			part.visibility_range_end_margin = 5.0
	world.add_child(building)
	out["own"] = await _walk(building)
	building.free()
	return out


# The median of 60 frames: a frame the machine interrupts would weigh on a mean, most of all on the MultiMesh's 0.1 ms.
func _cpu_ms() -> float:
	var viewport := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(viewport, true)
	await _settle()
	var times: Array[float] = []
	for i in 60:
		await process_frame
		times.append(RenderingServer.viewport_get_measured_render_time_cpu(viewport) + RenderingServer.get_frame_setup_time_cpu())
	times.sort()
	return snappedf((times[29] + times[30]) / 2.0, 0.001)


func _grid(i: int) -> Vector3:
	return Vector3((i % 100) - 50, int(i / 100) % 100 - 50, -80)


func _multimesh(world: Node3D) -> Dictionary:
	var out := {}
	var box := BoxMesh.new()
	box.size = Vector3(0.5, 0.5, 0.5)
	var material := StandardMaterial3D.new()
	for count in [200, 10000]:
		var group := Node3D.new()
		world.add_child(group)
		for i in count:
			var part := MeshInstance3D.new()
			part.mesh = box
			part.material_override = material
			part.position = _grid(i)
			group.add_child(part)
		var nodes := {"objects": await _objects(), "draws": _info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), "cpu_ms": await _cpu_ms()}
		group.free()
		var many := MultiMesh.new()
		many.transform_format = MultiMesh.TRANSFORM_3D
		many.mesh = box
		many.instance_count = count
		for i in count:
			many.set_instance_transform(i, Transform3D(Basis(), _grid(i)))
		var instance := MultiMeshInstance3D.new()
		instance.multimesh = many
		instance.material_override = material
		world.add_child(instance)
		var one := {"objects": await _objects(), "draws": _info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), "cpu_ms": await _cpu_ms()}
		instance.free()
		out[str(count)] = {"nodes": nodes, "multimesh": one}
	return out


# Pixels of the window that differ from the empty frame.
func _covered(empty: Image) -> int:
	await _settle()
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	var count := 0
	for y in range(0, frame.get_height()):
		for x in range(0, frame.get_width()):
			var a := frame.get_pixel(x, y)
			var b := empty.get_pixel(x, y)
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.06:
				count += 1
	return count


func _tree() -> Node3D:
	var tree := Node3D.new()
	tree.name = "Tree"
	var trunk := MeshInstance3D.new()
	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = 0.3
	trunk_mesh.bottom_radius = 0.4
	trunk_mesh.height = 3.0
	trunk.mesh = trunk_mesh
	trunk.position = Vector3(0, 1.5, 0)
	var bark := StandardMaterial3D.new()
	bark.albedo_color = Color(0.45, 0.3, 0.15)
	trunk.material_override = bark
	tree.add_child(trunk)
	var crown := MeshInstance3D.new()
	var crown_mesh := SphereMesh.new()
	crown_mesh.radius = 2.0
	crown_mesh.height = 4.0
	crown.mesh = crown_mesh
	crown.position = Vector3(0, 4.5, 0)
	var leaves := StandardMaterial3D.new()
	leaves.albedo_color = Color(0.2, 0.6, 0.2)
	crown.material_override = leaves
	tree.add_child(crown)
	return tree


func _impostor(world: Node3D, sun: DirectionalLight3D) -> Dictionary:
	var out := {}
	await _settle()
	await RenderingServer.frame_post_draw
	var empty_frame := root.get_texture().get_image()
	var tree := _tree()
	var box := Impostor.bounds(tree)
	out["bounds"] = [snappedf(box.position.y, 0.01), snappedf(box.size.x, 0.01), snappedf(box.size.y, 0.01), snappedf(box.size.z, 0.01)]
	out["view_size"] = Impostor.view_size(box)
	var lamp := OmniLight3D.new()
	lamp.omni_range = 10.0
	tree.add_child(lamp)
	out["view_size_with_lamp"] = Impostor.view_size(Impostor.bounds(tree))
	lamp.free()
	var texture: ImageTexture = await Impostor.bake(tree, world, 256, sun)
	out["baked"] = texture != null
	if texture == null:
		return out
	var image := texture.get_image()
	out["size"] = [image.get_width(), image.get_height()]
	out["corner_alpha"] = image.get_pixel(0, 0).a
	out["crown_alpha"] = image.get_pixel(128, 64).a
	out["mipmaps"] = image.has_mipmaps()
	var quad := Impostor.sprite(texture, box)
	out["pixel_size"] = snappedf(quad.pixel_size, 0.0001)
	out["billboard"] = quad.billboard
	# The model and then its quad, 30 m away: the same pixels covered, near enough.
	tree.position = Vector3(0, -3, -30)
	world.add_child(tree)
	out["model_pixels"] = await _covered(empty_frame)
	Impostor.link(tree, quad, 40.0, 2.0)
	tree.position = Vector3(0, -3, -30)
	quad.transform = Transform3D(Basis(), tree.position + box.get_center())
	tree.visible = false
	quad.visibility_range_begin = 0.0
	out["quad_pixels"] = await _covered(empty_frame)
	quad.visibility_range_begin = 40.0
	tree.visible = true
	# Swapped by distance: two parts near, one quad far, the hysteresis either side.
	var walk := []
	for z in [30, 41, 43, 41, 37, 30]:
		tree.position = Vector3(0, -3, -z)
		quad.transform = Transform3D(Basis(), tree.position + box.get_center())
		walk.append([z, await _objects()])
	out["walk"] = walk
	out["ranges"] = [(tree.get_child(0) as GeometryInstance3D).visibility_range_end, quad.visibility_range_begin, quad.visibility_range_begin_margin]
	out["sibling"] = quad.get_parent() == world
	tree.free()
	quad.free()
	# A model 30 m wide (two boxes at x -15 and +15) linked at 40 m: its parts follow the quad, so they swap together at
	# the quad's distance; with ranges of their own both boxes (41.8 m away at 39) would go before the quad came.
	var wide := Node3D.new()
	for x in [-15.0, 15.0]:
		var part := MeshInstance3D.new()
		part.mesh = BoxMesh.new()
		part.position = Vector3(x, 0, 0)
		wide.add_child(part)
	world.add_child(wide)
	var wide_quad := Impostor.sprite(texture, Impostor.bounds(wide))
	Impostor.link(wide, wide_quad, 40.0)
	var wide_walk := []
	for z in [20, 39, 41, 60]:
		wide.position = Vector3(0, 0, -z)
		wide_quad.position = wide.position
		wide_walk.append([z, await _objects()])
	out["wide_walk"] = wide_walk
	wide.free()
	wide_quad.free()
	return out


func _lods() -> Dictionary:
	var sphere := SphereMesh.new()
	sphere.radial_segments = 128
	sphere.rings = 64
	var importer := ImporterMesh.new()
	importer.add_surface(Mesh.PRIMITIVE_TRIANGLES, sphere.get_mesh_arrays())
	importer.generate_lods(25.0, 60.0, [])
	return {"triangles": sphere.get_mesh_arrays()[Mesh.ARRAY_INDEX].size() / 3, "lods": importer.get_surface_lod_count(0)}


func _names() -> Dictionary:
	var missing := []
	for c in ["StreamedTexture2D", "TextureStreaming", "ResourceImporterStreamedTexture", "MultiMeshInstance3D", "OccluderInstance3D", "ImporterMesh", "Sprite3D", "VisibleOnScreenEnabler3D"]:
		if not ClassDB.class_exists(c):
			missing.append(c)
	for p in ["visibility_range_begin", "visibility_range_end", "visibility_range_begin_margin", "visibility_range_end_margin", "visibility_range_fade_mode", "visibility_parent", "lod_bias"]:
		if not ClassDB.class_has_method("GeometryInstance3D", "get_" + p):
			missing.append("GeometryInstance3D." + p)
	for m in ["set_instance_transform", "set_instance_color", "set_use_colors"]:
		if not ClassDB.class_has_method("MultiMesh", m):
			missing.append("MultiMesh." + m)
	if not ClassDB.class_has_method("Viewport", "get_mesh_lod_threshold"):
		missing.append("Viewport.mesh_lod_threshold")
	var settings := {}
	for key in ["rendering/textures/streaming/enabled", "rendering/textures/streaming/memory_budget_mb", "rendering/textures/streaming/max_lod", "rendering/mesh_lod/lod_change/threshold_pixels", "rendering/occlusion_culling/use_occlusion_culling"]:
		if ProjectSettings.has_setting(key):
			settings[key] = ProjectSettings.get_setting(key)
		else:
			missing.append(key)
	var grid := GridMap.new()
	var cell := grid.cell_size.x
	grid.free()
	return {"missing": missing, "settings": settings, "model_front": [Vector3.MODEL_FRONT.x, Vector3.MODEL_FRONT.y, Vector3.MODEL_FRONT.z], "grid_cell": cell, "fade": [GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED, GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF, GeometryInstance3D.VISIBILITY_RANGE_FADE_DEPENDENCIES]}


func _initialize() -> void:
	var out := {"renderer": RenderingServer.get_current_rendering_method()}
	var world := Node3D.new()
	root.add_child(world)
	camera = Camera3D.new()
	camera.far = 4000.0
	world.add_child(camera)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -30, 0)
	world.add_child(sun)
	await _settle()
	out["hlod"] = await _hlod(world)
	out["multimesh"] = await _multimesh(world)
	out["impostor"] = await _impostor(world, sun)
	out["lods"] = _lods()
	out["names"] = _names()
	print("GEOMETRY ", JSON.stringify(out))
	quit()
