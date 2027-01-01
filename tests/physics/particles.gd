## tests/Test-Physics.ps1 runs this on each renderer with a display: what the particles page of the godot-shaders-vfx
## skill quotes about flipbooks, soft particles, GPU particle collision and attractors, and decals, measured in pixels
## of 640 x 360 frames, printed as one "PARTICLES {json}" line.
extends SceneTree

var _world: Node3D


func _initialize() -> void:
	await process_frame
	var out := {"renderer": RenderingServer.get_current_rendering_method()}
	var material := StandardMaterial3D.new()
	var process := ParticleProcessMaterial.new()
	var decal := Decal.new()
	out["defaults"] = {"proximity_fade_distance": material.proximity_fade_distance, "proximity_fade_enabled": material.proximity_fade_enabled,
		"particles_anim_h_frames": material.particles_anim_h_frames, "particles_anim_v_frames": material.particles_anim_v_frames,
		"anim_speed_max": process.anim_speed_max, "collision_mode": process.collision_mode, "direction": [process.direction.x, process.direction.y, process.direction.z],
		"decal_size": [decal.size.x, decal.size.y, decal.size.z]}
	decal.free()
	out["flipbook"] = await _flipbook()
	out["soft"] = await _soft()
	out["collision"] = await _collision()
	out["attractor"] = await _attractor()
	out["decal"] = await _decal()
	print("PARTICLES ", JSON.stringify(out))
	quit()


func _fresh(camera_at: Vector3, look: Vector3) -> void:
	if _world != null:
		_world.free()
	_world = Node3D.new()
	root.add_child(_world)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color.BLACK
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color.WHITE
	env.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	_world.add_child(env)
	var camera := Camera3D.new()
	_world.add_child(camera)
	camera.look_at_from_position(camera_at, look)
	camera.current = true


func _frames(n: int) -> void:
	for i in n:
		await process_frame


## Waits `seconds` of real time: particles move by the frame's delta, and frames under Xvfb do not keep to 60 a second.
func _wait(seconds: float) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		await process_frame


func _shot() -> Image:
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _unshaded(colour: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = colour
	return m


## A texture of two frames side by side, red then green.
func _two_frames() -> ImageTexture:
	var image := Image.create(32, 16, false, Image.FORMAT_RGBA8)
	image.fill_rect(Rect2i(0, 0, 16, 16), Color.RED)
	image.fill_rect(Rect2i(16, 0, 16, 16), Color.GREEN)
	return ImageTexture.create_from_image(image)


## One still particle at the origin, its texture two frames; returns the share of red and green among lit pixels.
## mode: "particles" (billboard_mode particles, particles_anim_h_frames 2), "enabled" (a plain billboard with the
## frames set), "none" (particles billboard, no frames set). offset and speed: anim_offset and anim_speed (whole runs
## through the frames over the particle's 100 s life).
func _flip_case(mode: String, offset: float, cpu: bool, speed := 0.0) -> Dictionary:
	_fresh(Vector3(0, 0, 3), Vector3.ZERO)
	var material := _unshaded(Color.WHITE)
	material.albedo_texture = _two_frames()
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED if mode == "enabled" else BaseMaterial3D.BILLBOARD_PARTICLES
	if mode != "none":
		material.particles_anim_h_frames = 2
		material.particles_anim_v_frames = 1
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	quad.material = material
	var node: Node3D
	if cpu:
		var p := CPUParticles3D.new()
		p.amount = 1
		p.lifetime = 100.0
		p.gravity = Vector3.ZERO
		p.initial_velocity_min = 0.0
		p.initial_velocity_max = 0.0
		p.anim_offset_min = offset
		p.anim_offset_max = offset
		p.anim_speed_min = speed
		p.anim_speed_max = speed
		p.mesh = quad
		node = p
	else:
		var p := GPUParticles3D.new()
		p.amount = 1
		p.lifetime = 100.0
		var process := ParticleProcessMaterial.new()
		process.gravity = Vector3.ZERO
		process.anim_offset_min = offset
		process.anim_offset_max = offset
		process.anim_speed_min = speed
		process.anim_speed_max = speed
		p.process_material = process
		p.draw_pass_1 = quad
		node = p
	_world.add_child(node)
	# Time, not frames: under Compatibility a GPUParticles3D added to the scene first drew a few frames late.
	await _wait(0.5)
	var image := await _shot()
	var red := 0
	var green := 0
	for y in image.get_height():
		for x in image.get_width():
			var c := image.get_pixel(x, y)
			if c.r > 0.5 and c.g < 0.3:
				red += 1
			elif c.g > 0.5 and c.r < 0.3:
				green += 1
	var lit := maxi(red + green, 1)
	return {"red": snappedf(float(red) / lit, 0.01), "green": snappedf(float(green) / lit, 0.01), "lit": red + green}


func _flipbook() -> Dictionary:
	var out := {}
	for cpu in [false, true]:
		var kind := "cpu" if cpu else "gpu"
		out[kind + "_frame0"] = await _flip_case("particles", 0.0, cpu)
		out[kind + "_frame1"] = await _flip_case("particles", 0.75, cpu)
	out["plain_billboard"] = await _flip_case("enabled", 0.75, false)
	out["no_frames"] = await _flip_case("none", 0.75, false)
	return out


## A grey quad standing in a white floor, seen from the front: the brightness of the quad's pixels just above the floor
## line and higher up, with and without proximity fade (fade distance 0.5 m), as a share of the unfaded quad.
func _soft() -> Dictionary:
	var out := {}
	for fade in [false, true]:
		_fresh(Vector3(0, 1.2, 3), Vector3(0, 0.3, 0))
		var floor := MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = Vector2(10, 10)
		floor.mesh = plane
		floor.material_override = _unshaded(Color(0.1, 0.1, 0.1))
		_world.add_child(floor)
		var quad := MeshInstance3D.new()
		var mesh := QuadMesh.new()
		mesh.size = Vector2(2, 2)
		quad.mesh = mesh
		var m := _unshaded(Color(1, 1, 1, 1))
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.proximity_fade_enabled = fade
		m.proximity_fade_distance = 0.5
		quad.material_override = m
		_world.add_child(quad)
		await _frames(5)
		var image := await _shot()
		var camera := root.get_viewport().get_camera_3d()
		var near := camera.unproject_position(Vector3(0, 0.05, 0))
		var high := camera.unproject_position(Vector3(0, 0.8, 0))
		out["fade" if fade else "plain"] = {"near": snappedf(image.get_pixelv(Vector2i(near)).r, 0.01), "high": snappedf(image.get_pixelv(Vector2i(high)).r, 0.01)}
	return out


## 200 particles falling from 2 m at 4 m/s² for a second and a half (4.5 m) onto a floor that only a GPUParticlesCollisionBox3D makes
## (nothing is drawn there): the share of particle pixels below the floor line, with and without the collider.
func _collision() -> Dictionary:
	var out := {}
	# The same floor as a box and as a signed distance field, which Compatibility does not draw with.
	for collide in ["none", "collider", "sdf"]:
		# Seeing 7 m below the floor: the fall is 4.5 m.
		_fresh(Vector3(0, 0, 10), Vector3.ZERO)
		var p := _falling(200)
		_world.add_child(p)
		if collide == "sdf":
			var slab := GPUParticlesCollisionSDF3D.new()
			slab.size = Vector3(10, 4, 10)
			slab.position = Vector3(0, -1, 0)
			slab.texture = _field(func(at: Vector3) -> Color: return Color(at.y * 4.0 - 3.0, 0, 0), Image.FORMAT_RF)
			_world.add_child(slab)
		elif collide == "collider":
			var box := GPUParticlesCollisionBox3D.new()
			box.size = Vector3(10, 1, 10)
			box.position = Vector3(0, -0.5, 0)
			_world.add_child(box)
		# From when the particles first show: a new system can draw late (its pipelines compiling on a slow machine).
		var line := int(root.get_viewport().get_camera_3d().unproject_position(Vector3.ZERO).y)
		var until := Time.get_ticks_msec() + 10000
		var seen := _split(await _shot(), line)
		while seen.above + seen.below == 0 and Time.get_ticks_msec() < until:
			await _frames(5)
			seen = _split(await _shot(), line)
		p.restart()
		await _wait(1.5)
		out[collide] = _split(await _shot(), line)
	return out


## A 16 x 16 x 16 Texture3D of value.call(place), the place 0 to 1 on each axis.
func _field(value: Callable, format: Image.Format) -> ImageTexture3D:
	var slices: Array[Image] = []
	for z in 16:
		var image := Image.create(16, 16, false, format)
		for y in 16:
			for x in 16:
				image.set_pixel(x, y, value.call((Vector3(x, y, z) + Vector3.ONE * 0.5) / 16.0))
		slices.append(image)
	var texture := ImageTexture3D.new()
	texture.create(format, 16, 16, 16, false, slices)
	return texture


## Red pixels above the floor's line on screen and more than 2 pixels below it.
func _split(image: Image, line: int) -> Dictionary:
	var above := 0
	var below := 0
	for y in image.get_height():
		for x in image.get_width():
			if image.get_pixel(x, y).r > 0.5:
				if y > line + 2:
					below += 1
				else:
					above += 1
	return {"below": below, "above": above}


func _falling(amount: int) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = 4.0
	p.explosiveness = 1.0
	p.one_shot = true
	p.visibility_aabb = AABB(Vector3(-10, -10, -10), Vector3(20, 20, 20))
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(1.5, 0.1, 0.5)
	process.gravity = Vector3(0, -4.0, 0)
	process.initial_velocity_min = 0.0
	process.initial_velocity_max = 0.0
	process.collision_mode = ParticleProcessMaterial.COLLISION_RIGID
	process.collision_friction = 1.0
	process.collision_bounce = 0.0
	p.process_material = process
	p.position = Vector3(0, 2, 0)
	var quad := QuadMesh.new()
	quad.size = Vector2(0.06, 0.06)
	var m := _unshaded(Color.RED)
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	quad.material = m
	p.draw_pass_1 = quad
	return p


## 200 still particles spread over a 3 m box, a GPUParticlesAttractorSphere3D of strength 30 and radius 4 at the middle:
## the lit pixels' mean distance from the middle of the frame after a second and a half, with and without it. Both start
## from the same places (a fixed seed): random ones alone moved the ratio between 0.49 and 0.58.
func _attractor() -> Dictionary:
	var out := {}
	for attract in ["none", "attractor", "vector"]:
		_fresh(Vector3(0, 0, 6), Vector3.ZERO)
		var p := _falling(200)
		p.position = Vector3.ZERO
		p.use_fixed_seed = true
		p.seed = 1
		var process := p.process_material as ParticleProcessMaterial
		process.gravity = Vector3.ZERO
		process.emission_box_extents = Vector3(1.5, 1.5, 0.1)
		process.collision_mode = ParticleProcessMaterial.COLLISION_DISABLED
		process.damping_min = 2.0
		process.damping_max = 2.0
		_world.add_child(p)
		if attract == "vector":
			# Every vector points to the middle: (0.5, 0.5, 0.5) in the texture is none.
			var field := GPUParticlesAttractorVectorField3D.new()
			field.size = Vector3(8, 8, 8)
			field.strength = 30.0
			field.texture = _field(func(at: Vector3) -> Color:
				var pull := (Vector3.ONE * 0.5 - at).normalized() * 0.5 + Vector3.ONE * 0.5
				return Color(pull.x, pull.y, pull.z), Image.FORMAT_RGBA8)
			_world.add_child(field)
		elif attract == "attractor":
			var sphere := GPUParticlesAttractorSphere3D.new()
			sphere.radius = 4.0
			sphere.strength = 30.0
			_world.add_child(sphere)
		# From when the particles first show, as in _collision: a system that draws late is attracted for less time.
		var until := Time.get_ticks_msec() + 10000
		var seen := _split(await _shot(), 0)
		while seen.above + seen.below == 0 and Time.get_ticks_msec() < until:
			await _frames(5)
			seen = _split(await _shot(), 0)
		p.restart()
		await _wait(1.5)
		var image := await _shot()
		var middle := Vector2(image.get_width(), image.get_height()) / 2.0
		var sum := 0.0
		var lit := 0
		for y in image.get_height():
			for x in image.get_width():
				if image.get_pixel(x, y).r > 0.5:
					sum += (Vector2(x, y) - middle).length()
					lit += 1
		out[attract] = snappedf(sum / maxi(lit, 1), 0.1)
	return out


## A red Decal on a white floor, seen from above: the colour under it.
func _decal() -> Dictionary:
	_fresh(Vector3(0, 3, 0.01), Vector3.ZERO)
	var floor := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(10, 10)
	floor.mesh = plane
	floor.material_override = _unshaded(Color.WHITE)
	_world.add_child(floor)
	var decal := Decal.new()
	var image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color.RED)
	decal.texture_albedo = ImageTexture.create_from_image(image)
	decal.size = Vector3(1, 0.4, 1)
	_world.add_child(decal)
	await _frames(5)
	var shot := await _shot()
	var c := shot.get_pixel(shot.get_width() / 2, shot.get_height() / 2)
	return {"r": snappedf(c.r, 0.01), "g": snappedf(c.g, 0.01)}
