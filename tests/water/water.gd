extends SceneTree
# Measures what godot-shaders-vfx's water.md quotes (#412) on whatever renderer it is started with, using the templates in
# ci/godot/templates/water. tests/Test-Water.ps1 runs it under Forward+, Mobile and Compatibility and checks the numbers.
# Prints one line, "WATER <json>". Pixels are read back as displayed (8-bit sRGB).
#   cpu       WaterWaves.height against a 60-step search for the rest point, and how far the naive displacement(p).y is off
#   points    heights at fixed points and times, against tests/water/points.json (the C# twin is held to the same file)
#   gpu       curtains hung along x and along z, their top edges moved by water_waves.gdshaderinc and read back from the
#             picture, against WaterWaves.displacement of the same rest points (the z curtain shows the z displacement)
#   shore     water.gdshader at a sloping shore: foam at the shore and none with it off, crest foam, a red box over the water that refraction must not smear onto it (and a copy without the depth test that
#             does), a green box under the water that shows through
#   depth     flat water over a sloping floor seen from above: the colour at 0.25 to 3.5 m, and with other camera planes
#   buoyancy  with "-- --buoyancy" (headless, --fixed-fps 60) only this: buoyancy.gd floating a box on the waves
#   cost      GPU ms of the shore with the water and with a plain StandardMaterial3D plane (printed, not checked)
# With "-- --save <path>" it also saves the shore as a scene (for shot).

const CALM := [Vector4(1.0, 0.0, 0.1, 8.0), Vector4(0.6, 0.8, 0.08, 5.0), Vector4(-0.4, 0.9, 0.06, 3.0)]

var water_shader: Shader
var world: Node3D
var camera: Camera3D
var report := {}


func _init() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _picture(settle := 4) -> Image:
	await _frames(settle)
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _rgb(c: Color) -> Array:
	return [int(round(c.r * 255.0)), int(round(c.g * 255.0)), int(round(c.b * 255.0))]


func _default_waves() -> Array[Vector4]:
	var waves: Array[Vector4] = []
	for parameter in WaterWaves.WAVE_PARAMETERS:
		waves.append(WaterWaves.default_wave(parameter))
	return waves


func _run() -> void:
	report["renderer"] = RenderingServer.get_current_rendering_method()
	water_shader = load("res://water.gdshader")
	report["cpu"] = _cpu()
	report["points"] = _points()
	var defaults := {}
	for parameter in WaterWaves.WAVE_PARAMETERS:
		var wave := WaterWaves.default_wave(parameter)
		defaults[parameter] = [wave.x, wave.y, wave.z, wave.w]
	report["defaults"] = defaults
	# The names water.md gives exist in this Godot.
	var missing := []
	for name in ["Environment.ssr_enabled", "Environment.fog_enabled", "Environment.fog_light_color", "Environment.fog_density",
			"Light3D.light_projector", "RigidBody3D.center_of_mass_mode", "RigidBody3D.linear_damp", "RigidBody3D.angular_damp", "Decal.texture_albedo"]:
		var parts: PackedStringArray = name.split(".")
		if not parts[1] in ClassDB.class_get_property_list(parts[0]).map(func(p: Dictionary) -> String: return p.name):
			missing.append(name)
	if not ClassDB.class_has_method("RenderingDevice", "texture_get_data"):
		missing.append("RenderingDevice.texture_get_data")
	if not ProjectSettings.has_setting("rendering/limits/time/time_rollover_secs") or int(ProjectSettings.get_setting("rendering/limits/time/time_rollover_secs")) != 3600:
		missing.append("rendering/limits/time/time_rollover_secs (3600)")
	report["missing_names"] = missing
	var args := OS.get_cmdline_user_args()
	if args.has("--buoyancy"):
		report = {"buoyancy": await _buoyancy()}
		print("WATER " + JSON.stringify(report))
		quit()
		return
	report["gpu"] = await _gpu()
	report["shore"] = await _shore()
	report["depth"] = await _depth()
	report["cost"] = await _cost()
	var at := args.find("--save")
	if at >= 0 and at + 1 < args.size():
		report["saved"] = _save(args[at + 1])
	print("WATER " + JSON.stringify(report))
	quit()


# WaterWaves.height against the height of the rest point found by a 60-step search (the template stops at 8), and how far
# the naive displacement(p).y is off.
func _cpu() -> Dictionary:
	var waves := _default_waves()
	var height_error := 0.0
	var naive := 0.0
	for t in [0.0, 1.3, 4.7, 11.0]:
		for i in 41:
			for j in 41:
				var p := Vector2(-20.0 + i, -20.0 + j)
				var rest := p
				for step in 60:
					var moved := WaterWaves.displacement(waves, rest, t)
					rest = p - Vector2(moved.x, moved.z)
				var exact := WaterWaves.displacement(waves, rest, t).y
				var height := WaterWaves.height(waves, p, t)
				height_error = maxf(height_error, absf(height - exact))
				naive = maxf(naive, absf(WaterWaves.displacement(waves, p, t).y - exact))
	var amplitude := 0.0
	var steepness := 0.0
	for wave in waves:
		amplitude += wave.z * wave.w / TAU
		steepness += wave.z
	return {"height_error": height_error, "naive_error": naive, "amplitude": amplitude, "steepness": steepness}


func _points() -> Array:
	var waves := _default_waves()
	var out := []
	for point in [[0.0, 0.0, 0.0], [3.5, -2.0, 1.25], [-7.0, 4.5, 6.0], [12.0, 9.0, 30.5]]:
		out.append({"x": point[0], "z": point[1], "t": point[2], "height": WaterWaves.height(waves, Vector2(point[0], point[1]), point[2])})
	return out


func _world(background: Color) -> void:
	if world != null:
		world.free()
	world = Node3D.new()
	root.add_child(world)
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = background
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.6, 0.65, 0.7)
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var holder := WorldEnvironment.new()
	holder.environment = environment
	world.add_child(holder)
	camera = Camera3D.new()
	world.add_child(camera)
	camera.make_current()


# Two curtains from y = -2 to 0, one along x (seen from +z) and one along z (seen from +x), each column moved as the water
# moves the point resting there: the top edge is the water's height at that rest point, and where the column lands shows
# the displacement along the curtain (x for one, z for the other). Orthographic, so each pixel row is a fixed height.
func _gpu() -> Dictionary:
	var out := {}
	for along in ["x", "z"]:
		out[along] = await _curtain(along)
	out["pixel"] = 3.0 / root.get_texture().get_height()
	return out


func _curtain(along: String) -> Dictionary:
	_world(Color.BLACK)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 3.0
	var shader := Shader.new()
	shader.code = "shader_type spatial;\nrender_mode unshaded, world_vertex_coords, cull_disabled;\n#include \"res://water_waves.gdshaderinc\"\nvoid vertex() {\n\tvec3 n;\n\tVERTEX += water_displacement(VERTEX.xz, n);\n}\nvoid fragment() {\n\tALBEDO = vec3(1.0);\n}\n"
	var material := ShaderMaterial.new()
	material.shader = shader
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(24.0, 2.0)
	mesh.subdivide_width = 1200
	mesh.center_offset = Vector3(0.0, -1.0, 0.0)
	if along == "x":
		mesh.orientation = PlaneMesh.FACE_Z
		camera.position = Vector3(0.0, 0.0, 10.0)
	else:
		mesh.orientation = PlaneMesh.FACE_X
		camera.position = Vector3(10.0, 0.0, 0.0)
		camera.rotation = Vector3(0.0, PI / 2.0, 0.0)
	var curtain := MeshInstance3D.new()
	curtain.mesh = mesh
	curtain.material_override = material
	world.add_child(curtain)
	var waves := _default_waves()
	var worst := 0.0
	var worst_naive := 0.0
	var columns := 0
	var missing := 0
	for t in [0.0, 2.5, 7.1]:
		material.set_shader_parameter("wave_time", t)
		var image := await _picture()
		var w := image.get_width()
		var h := image.get_height()
		var metres := camera.size / h
		for px in range(8, w - 8, 16):
			var edge := -1
			for row in h:
				if image.get_pixel(px, row).r > 0.5:
					edge = row
					break
			if edge < 0:
				missing += 1
				continue
			# Screen right is +x seen from +z, and -z seen from +x.
			var across := (px + 0.5 - w / 2.0) * metres
			var at := across if along == "x" else -across
			var measured := camera.position.y + camera.size / 2.0 - edge * metres
			# The rest point on the curtain's line whose column lands at at.
			var rest := at
			for step in 12:
				var moved := WaterWaves.displacement(waves, _on_line(along, rest), t)
				rest = at - (moved.x if along == "x" else moved.z)
			var expected := WaterWaves.displacement(waves, _on_line(along, rest), t).y
			worst = maxf(worst, absf(measured - expected))
			worst_naive = maxf(worst_naive, absf(measured - WaterWaves.displacement(waves, _on_line(along, at), t).y))
			columns += 1
	return {"columns": columns, "missing": missing, "max_error": worst, "naive_max_error": worst_naive}


func _on_line(along: String, v: float) -> Vector2:
	return Vector2(v, 0.0) if along == "x" else Vector2(0.0, v)


func _water_material(code_change := "") -> ShaderMaterial:
	var material := ShaderMaterial.new()
	if code_change == "":
		material.shader = water_shader
	else:
		var shader := Shader.new()
		shader.code = water_shader.code.replace("#include \"water_waves.gdshaderinc\"", "#include \"res://water_waves.gdshaderinc\"").replace("if (behind < surface) {", "if (false) {")
		material.shader = shader
	for i in CALM.size():
		material.set_shader_parameter(WaterWaves.WAVE_PARAMETERS[i], CALM[i])
	material.set_shader_parameter("wave_time", 1.0)
	material.set_shader_parameter("refraction", 0.12)
	return material


# Ground rising towards the camera, y = 0.15 (z + 4): the shore is at z = -4, the water 1.8 m deep at z = -16.
func _build_shore(material: ShaderMaterial) -> Dictionary:
	_world(Color(0.55, 0.65, 0.8))
	camera.position = Vector3(0.0, 4.0, 8.0)
	camera.look_at(Vector3(0.0, 0.0, -6.0))
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.9, 0.3, 0.0)
	world.add_child(sun)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(60.0, 60.0)
	ground.mesh = plane
	var sand := StandardMaterial3D.new()
	sand.albedo_color = Color(0.76, 0.7, 0.5)
	ground.material_override = sand
	ground.rotation.x = -atan(0.15)
	ground.position.y = 0.6
	world.add_child(ground)
	var water := MeshInstance3D.new()
	water.name = "Water"
	var surface := PlaneMesh.new()
	surface.size = Vector2(60.0, 60.0)
	surface.subdivide_width = 240
	surface.subdivide_depth = 240
	water.mesh = surface
	water.material_override = material
	world.add_child(water)
	var red := _box(Color(1.0, 0.0, 0.0), Vector3(2.0, 1.0, -6.0))
	var green := _box(Color(0.0, 1.0, 0.0), Vector3(-3.0, -1.0, -12.0))
	return {"water": water, "red": red, "green": green, "ground": ground, "sun": sun}


func _box(color: Color, at: Vector3) -> MeshInstance3D:
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	box.material_override = material
	box.position = at
	world.add_child(box)
	return box


func _at(image: Image, point: Vector3) -> Array:
	var p := camera.unproject_position(point)
	return _rgb(image.get_pixelv(Vector2i(p)))


func _red_mask(image: Image) -> Dictionary:
	var mask := {}
	for y in image.get_height():
		for x in image.get_width():
			var c := image.get_pixel(x, y)
			if c.r > 0.6 and c.r - maxf(c.g, c.b) > 0.35:
				mask[Vector2i(x, y)] = true
	return mask


func _shore() -> Dictionary:
	var out := {}
	var material := _water_material()
	var scene := _build_shore(material)
	var image := await _picture(6)
	out["foam_pixels"] = _foam(image)
	material.set_shader_parameter("shore_foam", 0.0)
	out["foam_pixels_shore_off"] = _foam(await _picture(6))
	material.set_shader_parameter("crest_foam_height", 0.05)
	out["foam_pixels_crests_low"] = _foam(await _picture(6))
	material.set_shader_parameter("shore_foam", 0.35)
	material.set_shader_parameter("crest_foam_height", 0.45)
	# The green box under the water: its top with the box and without.
	var top: Vector3 = scene["green"].position + Vector3(0.0, 0.5, 0.0)
	out["green_with"] = _at(image, top)
	scene["green"].visible = false
	out["green_without"] = _at(await _picture(6), top)
	scene["green"].visible = true
	# Red pixels where the red box is not: smeared onto the water by refraction.
	scene["water"].visible = false
	var mask := _red_mask(await _picture(6))
	scene["water"].visible = true
	out["red_box_pixels"] = mask.size()
	out["red_smeared"] = _smeared(await _picture(6), mask)
	scene["water"].material_override = _water_material("no depth test")
	out["red_smeared_without_test"] = _smeared(await _picture(6), mask)
	return out


# Foam: near-white pixels with at least as much blue as red (sand is yellow, the sky darker).
func _foam(image: Image) -> int:
	var count := 0
	for y in image.get_height():
		for x in image.get_width():
			var c := image.get_pixel(x, y)
			if minf(c.r, minf(c.g, c.b)) > 0.78 and c.b >= c.r:
				count += 1
	return count


# Flat water over a floor sloping from the shore at x = -5 down to 4 m deep at x = 5, seen from straight above: the colour
# at each depth, and again with other near and far planes.
func _depth() -> Dictionary:
	var material := _water_material()
	for parameter in WaterWaves.WAVE_PARAMETERS:
		material.set_shader_parameter(parameter, Vector4(1.0, 0.0, 0.0, 8.0))
	material.set_shader_parameter("shore_foam", 0.0)
	var scene := _build_shore(material)
	scene["red"].visible = false
	scene["green"].visible = false
	scene["ground"].rotation = Vector3(0.0, 0.0, -atan(0.4))
	scene["ground"].position = Vector3(-5.0, 0.0, 0.0)
	# A low sun, so its highlight is off the samples.
	scene["sun"].rotation = Vector3(-0.6, 0.8, 0.0)
	camera.position = Vector3(0.0, 12.0, 0.0)
	camera.look_at_from_position(camera.position, Vector3.ZERO, Vector3.FORWARD)
	camera.fov = 50.0
	var depths := [0.25, 0.5, 1.0, 2.0, 3.5]
	var out := {"depths": depths, "colours": [], "other_planes": []}
	var image := await _picture(6)
	for d in depths:
		out["colours"].append(_at(image, Vector3(-5.0 + d / 0.4, 0.0, 0.0)))
	camera.near = 0.5
	camera.far = 60.0
	image = await _picture(6)
	for d in depths:
		out["other_planes"].append(_at(image, Vector3(-5.0 + d / 0.4, 0.0, 0.0)))
	camera.near = 0.05
	camera.far = 4000.0
	scene["water"].visible = false
	out["floor"] = _at(await _picture(6), Vector3(-5.0 + 1.0 / 0.4, 0.0, 0.0))
	return out


func _smeared(image: Image, mask: Dictionary) -> int:
	var count := 0
	for pixel in _red_mask(image):
		if not mask.has(pixel):
			count += 1
	return count


func _gpu_ms(frames: int) -> float:
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	await _frames(10)
	var total := 0.0
	for i in frames:
		await RenderingServer.frame_post_draw
		total += RenderingServer.viewport_get_measured_render_time_gpu(root.get_viewport_rid())
	return total / frames


func _cost() -> Dictionary:
	var scene := _build_shore(_water_material())
	var with_water := await _gpu_ms(60)
	var plain := StandardMaterial3D.new()
	plain.albedo_color = Color(0.1, 0.4, 0.5)
	scene["water"].material_override = plain
	var with_plane := await _gpu_ms(60)
	return {"water_ms": with_water, "plain_ms": with_plane}


# A 1 m box of 100 kg (run headless with --fixed-fps 60: faster than real time, the same physics steps), after 4 seconds
# and over 8 more: how far its centre stays from the surface and how upright it is.
#   ballast          dropped from 2 m onto the default waves, its centre of mass lowered by 0.35 m
#   no_ballast_<d>   the same without ballast, at drag d
#   calm_<f>         no ballast, calm water, float_depth f, started 10 degrees tilted: upright at 0.25 (0.25 / 0.25 > 0.5),
#                    rolled over at 1.0 (0.25 / 1.0 < 0.5)
func _buoyancy() -> Dictionary:
	var out := {}
	out["ballast"] = await _float(true, 4.0, false, 0.25)
	for drag in [2.0, 4.0, 10.0]:
		out["no_ballast_%d" % int(drag)] = await _float(false, drag, false, 0.25)
	for depth in [0.25, 1.0]:
		out["calm_%s" % str(depth)] = await _float(false, 4.0, true, depth)
	return out


func _float(ballast: bool, drag: float, calm: bool, float_depth: float) -> Dictionary:
	_world(Color.BLACK)
	var material := ShaderMaterial.new()
	material.shader = water_shader
	if calm:
		for parameter in WaterWaves.WAVE_PARAMETERS:
			material.set_shader_parameter(parameter, Vector4(1.0, 0.0, 0.0, 8.0))
	var waves := WaterWaves.new()
	waves.material = material
	world.add_child(waves)
	var body := RigidBody3D.new()
	body.mass = 100.0
	if ballast:
		body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
		body.center_of_mass = Vector3(0.0, -0.35, 0.0)
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	body.add_child(shape)
	var floater: Node = load("res://buoyancy.gd").new()
	floater.waves = waves
	floater.drag = drag
	floater.float_depth = float_depth
	body.add_child(floater)
	if calm:
		# Floating at its depth (the points float_depth under), tilted 10 degrees about z.
		body.position = Vector3(1.0, 0.5 - float_depth, -2.0)
		body.rotation = Vector3(0.0, 0.0, deg_to_rad(10.0))
	else:
		body.position = Vector3(1.0, 2.0, -2.0)
	world.add_child(body)
	var gaps := []
	var lowest_up := 1.0
	var start := waves.time
	while waves.time - start < 12.0:
		await physics_frame
		if waves.time - start < 4.0:
			continue
		var at := body.global_position
		gaps.append(at.y - waves.height_at(at.x, at.z))
		lowest_up = minf(lowest_up, body.global_basis.y.y)
	var mean := 0.0
	var worst := 0.0
	for gap in gaps:
		mean += gap
		worst = maxf(worst, absf(gap - 0.25))
	mean /= maxf(1.0, gaps.size())
	var surface := waves.height_at(0.0, 0.0)
	return {"samples": gaps.size(), "mean_gap": mean, "max_off": worst, "lowest_up": lowest_up, "final_up": body.global_basis.y.y,
		"under_below": waves.is_under(Vector3(0.0, surface - 0.05, 0.0)), "under_above": waves.is_under(Vector3(0.0, surface + 0.05, 0.0))}


# The shore with a WaterWaves node driving the waves, saved for shot.
func _save(path: String) -> String:
	var scene := _build_shore(_water_material())
	var waves := WaterWaves.new()
	waves.name = "WaterWaves"
	waves.material = scene["water"].material_override
	world.add_child(waves)
	world.remove_child(camera)
	var root_node := Node3D.new()
	root_node.name = "Shore"
	for child in world.get_children():
		child.reparent(root_node)
	root_node.add_child(camera)
	camera.position = Vector3(0.0, 4.0, 8.0)
	camera.look_at_from_position(camera.position, Vector3(0.0, 0.0, -6.0))
	for child in root_node.get_children():
		child.owner = root_node
	var packed := PackedScene.new()
	packed.pack(root_node)
	var error := ResourceSaver.save(packed, path)
	root_node.free()
	return error_string(error)
