extends SceneTree
# Measures the lighting skill's atmosphere page (#411) on one renderer (run under a display, once per renderer): which fog
# each draws, the wind and cloud templates' GPU values against their CPU twins, the clouds seen in the sky as the coverage
# rises, their shadows on the ground, and the names and defaults the page quotes. Prints one ATMOSPHERE line of JSON for
# tests/Test-Atmosphere.ps1.

var wind: Node
var clouds: Node


func _frame(frames := 6) -> Image:
	for i in frames:
		await process_frame
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _luma(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b


func _mean_luma(img: Image) -> float:
	var total := 0.0
	var n := 0
	for y in range(0, img.get_height(), 4):
		for x in range(0, img.get_width(), 4):
			total += _luma(img.get_pixel(x, y))
			n += 1
	return snappedf(total / n, 0.0001)


# Fog: the mean brightness of a valley with each kind of fog on, and the time a frame takes.
func _fog() -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	env.sky.sky_material = PhysicalSkyMaterial.new()
	var holder := WorldEnvironment.new()
	holder.environment = env
	world.add_child(holder)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-20, 180, 0)
	sun.shadow_enabled = true
	world.add_child(sun)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(400, 400)
	ground.mesh = plane
	world.add_child(ground)
	for x in [-6.0, 6.0]:
		var wall := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(10, 12, 1)
		wall.mesh = box
		wall.position = Vector3(x, 6, -20)
		world.add_child(wall)
	var camera := Camera3D.new()
	camera.position = Vector3(0, 3, 10)
	camera.far = 1000.0
	world.add_child(camera)
	camera.make_current()
	var out := {}
	out["none"] = _mean_luma(await _frame(30))
	env.fog_enabled = true
	out["exponential"] = _mean_luma(await _frame(30))
	env.fog_mode = Environment.FOG_MODE_DEPTH
	out["depth"] = _mean_luma(await _frame(30))
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.0
	env.fog_height_density = 0.5
	env.fog_height = 2.0
	out["height"] = _mean_luma(await _frame(30))
	env.fog_enabled = false
	env.volumetric_fog_enabled = true
	out["volumetric"] = _mean_luma(await _frame(30))
	sun.light_volumetric_fog_energy = 0.0
	out["volumetric_no_sun"] = _mean_luma(await _frame(30))
	sun.light_volumetric_fog_energy = 1.0
	var volume := FogVolume.new()
	volume.size = Vector3(6, 6, 6)
	volume.position = Vector3(0, 3, 0)
	volume.material = FogMaterial.new()
	world.add_child(volume)
	out["fog_volume"] = _mean_luma(await _frame(30))
	# Fog only inside the volume: the Environment's own density at 0.
	env.volumetric_fog_density = 0.0
	out["volume_only"] = _mean_luma(await _frame(30))
	volume.visible = false
	out["density_zero"] = _mean_luma(await _frame(30))
	volume.visible = true
	env.volumetric_fog_enabled = false
	out["fog_volume_alone"] = _mean_luma(await _frame(30))
	world.free()
	return out


# The GPU's wind and cover, written by readback.gdshader, against wind.gd and clouds.gd at the same points.
func _readback() -> Dictionary:
	var size := root.get_visible_rect().size
	var rect := ColorRect.new()
	rect.size = size
	var material := ShaderMaterial.new()
	material.shader = load("res://readback.gdshader")
	var extent := Vector2(512.0, 288.0)
	material.set_shader_parameter("extent", extent)
	rect.material = material
	root.add_child(rect)
	var img := await _frame()
	var speed_error := 0.0
	var cover_error := 0.0
	var gust_error := 0.0
	var samples := 0
	var covered := 0
	for gy in range(8, int(size.y), 16):
		for gx in range(8, int(size.x), 16):
			var uv := Vector2((gx + 0.5) / size.x, (gy + 0.5) / size.y)
			var p := Vector3((uv.x - 0.5) * extent.x, 0.0, (uv.y - 0.5) * extent.y)
			var c := img.get_pixel(gx, gy)
			var cpu_speed: float = wind.velocity_at(p, wind.time).length()
			var cpu_cover: float = clouds.cover_at(Vector2(p.x, p.z), wind)
			var cpu_gust: float = wind.gust_at(p, wind.time)
			speed_error = maxf(speed_error, absf(c.r * 40.0 - cpu_speed))
			cover_error = maxf(cover_error, absf(c.g - cpu_cover))
			gust_error = maxf(gust_error, absf(c.b - cpu_gust))
			samples += 1
			if cpu_cover > 0.5:
				covered += 1
	rect.free()
	return {"samples": samples, "speed_error": snappedf(speed_error, 0.001), "cover_error": snappedf(cover_error, 0.0001), "gust_error": snappedf(gust_error, 0.0001), "covered": snappedf(float(covered) / samples, 0.001)}


func _sky_world() -> Array:
	var world := Node3D.new()
	root.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	var sky_material := ShaderMaterial.new()
	sky_material.shader = load("res://clouds_sky.gdshader")
	env.sky.sky_material = sky_material
	env.sky.process_mode = Sky.PROCESS_MODE_REALTIME
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var holder := WorldEnvironment.new()
	holder.environment = env
	world.add_child(holder)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-60, 30, 0)
	world.add_child(sun)
	return [world, env, sun, sky_material]


# The share of an upward view that is cloud, as the coverage rises; and the sky's cost against a PhysicalSkyMaterial.
func _sky() -> Dictionary:
	var parts := await _sky_world()
	var world: Node3D = parts[0]
	var camera := Camera3D.new()
	camera.rotation_degrees = Vector3(70, 0, 0)
	world.add_child(camera)
	camera.make_current()
	var out := {}
	var clear := await _frame()
	for coverage in [0.0, 0.3, 0.6, 0.9]:
		clouds.coverage = coverage
		clouds._publish()
		var img := await _frame()
		var cloudy := 0
		var n := 0
		for y in range(0, img.get_height(), 4):
			for x in range(0, img.get_width(), 4):
				# A cloud is greyer and brighter than the blue it covers.
				var c := img.get_pixel(x, y)
				if c.r > 0.4 and absf(c.r - c.b) < 0.2:
					cloudy += 1
				n += 1
		out[str(coverage)] = snappedf(float(cloudy) / n, 0.001)
	clouds.coverage = 0.45
	clouds._publish()
	world.free()
	return out


# The ground from above under a high sun: under each sample point, the CPU's light through the layer against the picture.
func _shadows() -> Dictionary:
	var parts := await _sky_world()
	var world: Node3D = parts[0]
	var env: Environment = parts[1]
	var sun: DirectionalLight3D = parts[2]
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.BLACK
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(8000, 8000)
	plane.subdivide_width = 0
	ground.mesh = plane
	var material := ShaderMaterial.new()
	material.shader = load("res://cloud_shadow.gdshader")
	material.set_shader_parameter("albedo", Color(0.8, 0.8, 0.8))
	material.set_shader_parameter("cloud_shadow", 0.6)
	ground.material_override = material
	world.add_child(ground)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 3000.0
	camera.position = Vector3(0, 100, 0)
	camera.rotation_degrees = Vector3(-90, 0, 0)
	camera.far = 500.0
	world.add_child(camera)
	camera.make_current()
	var img := await _frame()
	# A light shines along its -Z: the sun is toward +Z.
	var to_sun := sun.global_transform.basis.z
	var size := Vector2(img.get_width(), img.get_height())
	var open := []
	var shaded := []
	# Every sample's brightness against the open ground's times the CPU's light through the layer.
	var samples := []
	for gy in range(4, int(size.y), 12):
		for gx in range(4, int(size.x), 12):
			var ray_from := camera.project_ray_origin(Vector2(gx + 0.5, gy + 0.5))
			var p := Vector3(ray_from.x, 0.0, ray_from.z)
			var lit: float = clouds.light_at(p, to_sun, 0.6, wind)
			# The picture is sRGB; the light adds up in linear.
			var luma := _luma(img.get_pixel(gx, gy).srgb_to_linear())
			samples.append([lit, luma])
			if lit > 0.99:
				open.append(luma)
			elif lit < 0.6:
				shaded.append(luma)
	world.free()
	var mean := func(values: Array) -> float:
		var total := 0.0
		for v in values:
			total += v
		return total / maxf(values.size(), 1.0)
	var open_luma: float = mean.call(open)
	var errors := []
	for s in samples:
		errors.append(absf(s[1] - open_luma * s[0]) / maxf(open_luma, 0.0001))
	errors.sort()
	var worst: float = errors[errors.size() - 1]
	var p95: float = errors[int(errors.size() * 0.95)]
	return {"open": open.size(), "shaded": shaded.size(), "open_luma": snappedf(open_luma, 0.0001), "shaded_luma": snappedf(mean.call(shaded), 0.0001), "worst_error": snappedf(worst, 0.0001), "p95_error": snappedf(p95, 0.0001)}


# Reflections of the clouds: a mirror ball seen from above reflects the sky straight up. The clouds go from none to
# overcast through their global uniform, with the Sky's process_mode Automatic and Real-Time, and with clouds.gd touching
# the sky's material each frame or not, or the camera moving 1 cm. The ball's linear brightness before and after.
func _radiance() -> Dictionary:
	var out := {}
	for mode in [Sky.PROCESS_MODE_AUTOMATIC, Sky.PROCESS_MODE_REALTIME]:
		for how in ["global", "material", "camera"]:
			var parts := await _sky_world()
			var world: Node3D = parts[0]
			var env: Environment = parts[1]
			env.sky.process_mode = mode
			var ball := MeshInstance3D.new()
			var sphere := SphereMesh.new()
			ball.mesh = sphere
			var mirror := StandardMaterial3D.new()
			mirror.metallic = 1.0
			mirror.roughness = 0.0
			ball.material_override = mirror
			world.add_child(ball)
			var camera := Camera3D.new()
			camera.position = Vector3(0, 3, 0)
			camera.rotation_degrees = Vector3(-90, 0, 0)
			world.add_child(camera)
			camera.make_current()
			clouds.coverage = 0.0
			clouds.sky_material = parts[3] if how == "material" else null
			clouds._publish()
			var img := await _frame(30)
			var centre := Vector2i(img.get_width() / 2, img.get_height() / 2)
			var before := _luma(img.get_pixel(centre.x, centre.y).srgb_to_linear())
			clouds.coverage = 0.95
			if how == "camera":
				camera.position.x += 0.01
			for i in 60:
				clouds._publish()
				await process_frame
			img = await _frame(2)
			var after := _luma(img.get_pixel(centre.x, centre.y).srgb_to_linear())
			out[("automatic" if mode == Sky.PROCESS_MODE_AUTOMATIC else "realtime") + "_" + how] = [snappedf(before, 0.001), snappedf(after, 0.001)]
			world.free()
	clouds.coverage = 0.45
	clouds.sky_material = null
	clouds._publish()
	return out


func _names() -> Dictionary:
	var missing := []
	for c in ["PhysicalSkyMaterial", "ProceduralSkyMaterial", "PanoramaSkyMaterial", "FogVolume", "FogMaterial", "GPUParticlesCollisionHeightField3D", "GPUParticlesCollisionBox3D", "GPUParticlesAttractorVectorField3D"]:
		if not ClassDB.class_exists(c):
			missing.append(c)
	for pair in [["Environment", "fog_aerial_perspective"], ["Environment", "fog_sun_scatter"], ["Environment", "fog_height_density"], ["Environment", "volumetric_fog_temporal_reprojection_enabled"], ["DirectionalLight3D", "light_volumetric_fog_energy"], ["Sky", "process_mode"], ["PhysicalSkyMaterial", "night_sky"], ["PhysicalSkyMaterial", "turbidity"], ["GPUParticles3D", "collision_base_size"], ["ParticleProcessMaterial", "gravity"]]:
		var names := []
		for property in ClassDB.class_get_property_list(pair[0]):
			names.append(property["name"])
		if not pair[1] in names:
			missing.append(pair[0] + "." + pair[1])
	var env := Environment.new()
	var sky := PhysicalSkyMaterial.new()
	var fog := FogMaterial.new()
	var volume := FogVolume.new()
	var sun := DirectionalLight3D.new()
	var defaults := {"fog_density": env.fog_density, "fog_depth_begin": env.fog_depth_begin, "fog_depth_end": env.fog_depth_end,
		"volumetric_fog_density": env.volumetric_fog_density, "volumetric_fog_length": env.volumetric_fog_length,
		"volumetric_fog_temporal_reprojection_amount": env.volumetric_fog_temporal_reprojection_amount, "turbidity": sky.turbidity,
		"rayleigh_coefficient": sky.rayleigh_coefficient, "mie_coefficient": sky.mie_coefficient, "fog_material_density": fog.density,
		"fog_volume_size": [volume.size.x, volume.size.y, volume.size.z], "light_volumetric_fog_energy": sun.light_volumetric_fog_energy,
		"sky_process_mode": Sky.new().process_mode}
	volume.free()
	sun.free()
	return {"missing": missing, "defaults": defaults}


func _initialize() -> void:
	var out := {"renderer": RenderingServer.get_current_rendering_method()}
	# The autoloads a game adds, here added before any shader loads: they declare the globals the shaders read.
	wind = load("res://wind.gd").new()
	wind.direction_degrees = 60.0
	wind.strength = 6.0
	wind.gust_strength = 4.0
	root.add_child(wind)
	clouds = load("res://clouds.gd").new()
	clouds.coverage = 0.45
	clouds.cloud_size = 600.0
	clouds.height = 1500.0
	clouds.softness = 0.15
	root.add_child(clouds)
	# After the first frame: a node turns its processing on when it becomes ready.
	await process_frame
	wind.set_process(false)
	clouds.set_process(false)
	wind.time = 37.25
	wind._publish()
	clouds._publish()
	out["fog"] = await _fog()
	out["readback"] = await _readback()
	out["sky"] = await _sky()
	out["shadows"] = await _shadows()
	out["radiance"] = await _radiance()
	out["names"] = _names()
	var direction: Vector2 = wind.direction()
	out["wind"] = {"direction_60": [snappedf(direction.x, 0.0001), snappedf(direction.y, 0.0001)]}
	# The CPU twins at fixed points (wind 60 degrees, 6 m/s, gusts 4; time 37.25 s; the layer 0.45, 600 m, 1500 m, 0.15):
	# tests/atmosphere-fixture-cs expects the same numbers from Wind.cs and Clouds.cs.
	var cpu := []
	var to_sun := Vector3(0.3, 0.8, 0.2).normalized()
	for p in [Vector3(0, 0, 0), Vector3(120, 0, -45), Vector3(-333, 5, 250)]:
		var v: Vector3 = wind.velocity_at(p, wind.time)
		cpu.append([snappedf(v.x, 0.0001), snappedf(v.z, 0.0001), snappedf(wind.gust_at(p, wind.time), 0.0001), snappedf(clouds.cover_at(Vector2(p.x, p.z), wind), 0.0001), snappedf(clouds.light_at(p, to_sun, 0.6, wind), 0.0001)])
	out["cpu"] = cpu
	# A second Wind and Clouds, as the next level brings: the globals are declared once, so no engine error.
	var wind_again: Node = load("res://wind.gd").new()
	var clouds_again: Node = load("res://clouds.gd").new()
	root.add_child(wind_again)
	root.add_child(clouds_again)
	await process_frame
	wind_again.free()
	clouds_again.free()
	print("ATMOSPHERE ", JSON.stringify(out))
	wind.free()
	clouds.free()
	quit()
