extends SceneTree
# Measures the godot-shaders-vfx skill's foliage page (#413) on one renderer (run under a display, once per renderer):
# alpha scissor, hash and alpha to coverage with and without MSAA (soft edge pixels, and how many pixels flip as the
# camera creeps); light through a leaf from behind (backlight); the visibility range's and the material's distance fades;
# foliage.gdshader's sway against the wind on the CPU, roots still, vertex-colour weights and pushers, on a mesh and on a
# MultiMesh instance; terrain.gdshaderinc's height blend against a plain fade; scatter.gd's points, rules and chunks; and
# the names and defaults the page quotes. Prints one FOLIAGE line of JSON for tests/Test-Foliage.ps1.

var wind: Node
var foliage_shader: Shader


func _frame(frames := 6) -> Image:
	for i in frames:
		await process_frame
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _luma(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b


# A black world: no sky, no ambient light, linear tonemapping, so a pixel is what the material and the lights give.
func _world() -> Node3D:
	var world := Node3D.new()
	root.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.BLACK
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var holder := WorldEnvironment.new()
	holder.environment = env
	world.add_child(holder)
	return world


func _camera(world: Node3D, position: Vector3, ortho_size := 0.0) -> Camera3D:
	var camera := Camera3D.new()
	camera.position = position
	if ortho_size > 0.0:
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = ortho_size
	world.add_child(camera)
	camera.make_current()
	return camera


# A leaf texture: green where a noise is above 0, clear elsewhere, so the edges wind like leaves'.
func _leaf_texture() -> ImageTexture:
	var noise := FastNoiseLite.new()
	noise.seed = 11
	noise.frequency = 0.045
	var img := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	for y in 256:
		for x in 256:
			img.set_pixel(x, y, Color(0, 1, 0, 1.0 if noise.get_noise_2d(x, y) > 0.0 else 0.0))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _alpha() -> Dictionary:
	var texture := _leaf_texture()
	var out := {}
	var cases := {
		"scissor": [BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR, BaseMaterial3D.ALPHA_ANTIALIASING_OFF, Viewport.MSAA_DISABLED],
		"scissor_msaa": [BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR, BaseMaterial3D.ALPHA_ANTIALIASING_OFF, Viewport.MSAA_4X],
		"coverage": [BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR, BaseMaterial3D.ALPHA_ANTIALIASING_ALPHA_TO_COVERAGE, Viewport.MSAA_DISABLED],
		"coverage_msaa": [BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR, BaseMaterial3D.ALPHA_ANTIALIASING_ALPHA_TO_COVERAGE, Viewport.MSAA_4X],
		"hash": [BaseMaterial3D.TRANSPARENCY_ALPHA_HASH, BaseMaterial3D.ALPHA_ANTIALIASING_OFF, Viewport.MSAA_DISABLED],
		"template_msaa": [-1, -1, Viewport.MSAA_4X],
	}
	for name: String in cases:
		var setup: Array = cases[name]
		var world := _world()
		var card := MeshInstance3D.new()
		var quad := QuadMesh.new()
		quad.size = Vector2(4, 4)
		card.mesh = quad
		if setup[0] == -1:
			var material := ShaderMaterial.new()
			material.shader = foliage_shader
			material.set_shader_parameter("albedo_texture", texture)
			material.set_shader_parameter("sway", 0.0)
			material.set_shader_parameter("flutter", 0.0)
			material.set_shader_parameter("backlight", Color.BLACK)
			card.material_override = material
			# Lit, unlike the others: a light straight on gives the leaf's green.
			var sun := DirectionalLight3D.new()
			world.add_child(sun)
		else:
			var material := StandardMaterial3D.new()
			material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			material.albedo_texture = texture
			material.transparency = setup[0]
			material.alpha_antialiasing_mode = setup[1]
			card.material_override = material
		world.add_child(card)
		var camera := _camera(world, Vector3(0, 0, 9))
		root.msaa_3d = setup[2]
		var frames: Array[Image] = []
		for i in 8:
			frames.append(await _frame(3))
			camera.position.x += 0.0042   # about a third of a pixel at this distance
		var top := 0.0
		for y in range(0, frames[0].get_height(), 2):
			for x in range(0, frames[0].get_width(), 2):
				top = maxf(top, frames[0].get_pixel(x, y).g)
		var drawn := 0
		var partial := 0
		var flips := 0
		for y in range(0, frames[0].get_height(), 2):
			for x in range(0, frames[0].get_width(), 2):
				var g := frames[0].get_pixel(x, y).g / maxf(top, 0.001)
				if g > 0.1:
					drawn += 1
					if g < 0.9:
						partial += 1
				for i in range(1, frames.size()):
					if absf(frames[i].get_pixel(x, y).g - frames[i - 1].get_pixel(x, y).g) / maxf(top, 0.001) > 0.5:
						flips += 1
		out[name] = {"partial": snappedf(float(partial) / maxi(drawn, 1), 0.0001), "flips": snappedf(float(flips) / (maxi(drawn, 1) * (frames.size() - 1)), 0.0001), "drawn": drawn}
		root.msaa_3d = Viewport.MSAA_DISABLED
		world.free()
	return out


# A grey leaf facing the camera, the sun behind it shining toward the camera (and, for reference, in front).
func _backlight() -> Dictionary:
	var out := {}
	for name in ["front", "back_face", "behind", "behind_backlight", "template_behind", "template_behind_black"]:
		var world := _world()
		var card := MeshInstance3D.new()
		var quad := QuadMesh.new()
		quad.size = Vector2(2, 2)
		card.mesh = quad
		if name.begins_with("template"):
			var material := ShaderMaterial.new()
			material.shader = foliage_shader
			material.set_shader_parameter("albedo", Color(0.5, 0.5, 0.5))
			material.set_shader_parameter("sway", 0.0)
			material.set_shader_parameter("flutter", 0.0)
			if name.ends_with("black"):
				material.set_shader_parameter("backlight", Color.BLACK)
			card.material_override = material
		else:
			var material := StandardMaterial3D.new()
			material.albedo_color = Color(0.5, 0.5, 0.5)
			material.cull_mode = BaseMaterial3D.CULL_DISABLED
			if name == "behind_backlight":
				material.backlight_enabled = true
				material.backlight = Color(0.5, 0.5, 0.5)
			card.material_override = material
		world.add_child(card)
		var sun := DirectionalLight3D.new()
		# A light shines along its -Z: rotated half a turn it shines toward +Z, at the camera through the leaf.
		# back_face: the camera behind the leaf (its normal facing away), the sun behind the camera.
		sun.rotation_degrees = Vector3(0, 0 if name == "front" else 180, 0)
		world.add_child(sun)
		var camera := _camera(world, Vector3(0, 0, -3 if name == "back_face" else 3))
		if name == "back_face":
			camera.rotation_degrees = Vector3(0, 180, 0)
		var img := await _frame()
		out[name] = snappedf(_luma(img.get_pixel(img.get_width() / 2, img.get_height() / 2).srgb_to_linear()), 0.0001)
		world.free()
	return out


# A material's pixel-dither distance fade (min 10 m, max 20 m): a white box's share of its own pixels at each distance.
# And a visibility range's end (40 m, margin 10, fade Self) as the camera backs away from a box 4 m across, 0.25 m a
# frame: at each distance the box's fully lit and partly lit pixels.
func _fades() -> Dictionary:
	var out := {"range": {}, "dither": {}, "dither_out": {}}
	var reference := {}
	for kind in ["reference", "dither", "dither_out"]:
		for distance in [5.0, 12.5, 15.0, 17.5, 25.0]:
			var world := _world()
			var box := MeshInstance3D.new()
			var cube := BoxMesh.new()
			cube.size = Vector3(1, 1, 1) * (distance / 10.0)   # the same size on screen at every distance
			box.mesh = cube
			var material := StandardMaterial3D.new()
			material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			if kind != "reference":
				# min below max fades in with distance (near the camera out); min above max fades out far away.
				material.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_DITHER
				material.distance_fade_min_distance = 10.0 if kind == "dither" else 20.0
				material.distance_fade_max_distance = 20.0 if kind == "dither" else 10.0
			box.material_override = material
			box.position = Vector3(0, 0, -distance)
			world.add_child(box)
			var camera := _camera(world, Vector3.ZERO)
			camera.far = 200.0
			var img := await _frame()
			var lit := 0
			for y in range(0, img.get_height(), 2):
				for x in range(0, img.get_width(), 2):
					if img.get_pixel(x, y).r > 0.5:
						lit += 1
			world.free()
			if kind == "reference":
				reference[distance] = lit
			else:
				out[kind][str(distance)] = snappedf(float(lit) / maxi(reference[distance], 1), 0.001)
	var world := _world()
	var box := MeshInstance3D.new()
	var cube := BoxMesh.new()
	cube.size = Vector3(4, 4, 4)
	box.mesh = cube
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	box.material_override = material
	box.visibility_range_end = 40.0
	box.visibility_range_end_margin = 10.0
	box.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	box.position = Vector3(0, 0, -30)
	world.add_child(box)
	var camera := _camera(world, Vector3.ZERO)
	camera.far = 200.0
	for step in 101:
		camera.position.z = 0.25 * step
		await process_frame
		await RenderingServer.frame_post_draw
		var distance := 30.0 + camera.position.z
		if fmod(distance, 2.0) != 0.0:
			continue
		var img := root.get_texture().get_image()
		var full := 0
		var part := 0
		for y in range(0, img.get_height(), 2):
			for x in range(0, img.get_width(), 2):
				var r := img.get_pixel(x, y).r
				if r > 0.95:
					full += 1
				elif r > 0.05:
					part += 1
		out["range"][str(int(distance))] = [full, part]
	world.free()
	return out

# A blade 1 m tall (its root at y = 0) seen from the side through an orthographic camera 2 m across: the x of its
# drawn pixels' middle in the bottom and the top rows, in metres.
func _blade_world(material: ShaderMaterial, as_multimesh := false, blade_colors := PackedColorArray(), tint := Color.WHITE) -> Array:
	var world := _world()
	var sun := DirectionalLight3D.new()
	world.add_child(sun)
	var mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.04, 0, 0), Vector3(0.04, 0, 0), Vector3(0.04, 1, 0), Vector3(-0.04, 1, 0)])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)])
	if not blade_colors.is_empty():
		arrays[Mesh.ARRAY_COLOR] = blade_colors
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 2, 1, 0, 3, 2])
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	if as_multimesh:
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.mesh = mesh
		multimesh.use_colors = tint != Color.WHITE
		multimesh.instance_count = 1
		multimesh.set_instance_transform(0, Transform3D.IDENTITY)
		if multimesh.use_colors:
			multimesh.set_instance_color(0, tint)
		var node := MultiMeshInstance3D.new()
		node.multimesh = multimesh
		# The node at x = 5, its one instance at its origin: the root is the instance's place in the world.
		node.position = Vector3(5, 0, 0)
		world.add_child(node)
		_camera(world, Vector3(5, 0.5, 3), 2.0)
	else:
		var blade := MeshInstance3D.new()
		blade.mesh = mesh
		world.add_child(blade)
		_camera(world, Vector3(0, 0.5, 3), 2.0)
	return [world]


func _blade_x(img: Image, row_metres: float) -> float:
	var h := img.get_height()
	var w := img.get_width()
	# Orthographic: size is the view's height in metres (keep_height), centred on the camera at y = 0.5.
	var metres_per_pixel := 2.0 / h
	var y := int((0.5 + 1.0 - row_metres) / metres_per_pixel) - 1
	y = clampi(y, 0, h - 1)
	var total := 0.0
	var n := 0
	for x in w:
		if _luma(img.get_pixel(x, y)) > 0.05:
			total += x
			n += 1
	if n == 0:
		return NAN
	return (total / n + 0.5 - w / 2.0) * metres_per_pixel


# Where a blade's middle is at a row r metres up, when its top vertex leans lean metres: the quad is straight between
# its root and top vertices, and the top comes down lean^2 / 2 as it leans (plant_height 1).
func _expected_x(lean: float, r: float) -> float:
	return lean * r / (1.0 - lean * lean / 2.0)


func _blade_material() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = foliage_shader
	material.set_shader_parameter("albedo", Color(0.8, 0.8, 0.8))
	material.set_shader_parameter("flutter", 0.0)
	material.set_shader_parameter("sway", 0.02)
	material.set_shader_parameter("backlight", Color.BLACK)
	return material


func _sway() -> Dictionary:
	var out := {}
	# Wind toward +X, 6 m/s with gusts of 4: the top leans sway x the wind's speed, the root stays.
	wind.direction_degrees = 90.0
	wind.strength = 6.0
	wind.gust_strength = 4.0
	var leans := []
	var roots := []
	var expected := []
	for t in [3.0, 7.5]:
		wind.time = t
		wind._publish()
		var parts := _blade_world(_blade_material())
		var img := await _frame()
		var still := _blade_x(img, 0.02)
		var top := _blade_x(img, 0.7)
		roots.append(snappedf(still, 0.001))
		leans.append(snappedf(top, 0.001))
		# The top vertex leans the wind at the root x sway (weight 1 at the top).
		var v: Vector3 = wind.velocity_at(Vector3.ZERO, t)
		expected.append(snappedf(_expected_x(v.x * 0.02, 0.7), 0.001))
		(parts[0] as Node).free()
	out["roots"] = roots
	out["leans"] = leans
	out["expected"] = expected
	# Weights from the vertex colour's red: 0 at the root, 0.5 at the top (half the sway); and none painted (COLOR is
	# white, so the root moves too).
	wind.time = 3.0
	wind._publish()
	for name in ["painted_half", "unpainted", "tinted_multimesh"]:
		var material := _blade_material()
		material.set_shader_parameter("weight_from_color", true)
		var colors := PackedColorArray([Color(0, 0, 0), Color(0, 0, 0), Color(0.5, 0, 0), Color(0.5, 0, 0)]) if name == "painted_half" else PackedColorArray()
		# tinted_multimesh: no vertex colours, an instance colour with red 0.3: COLOR.r reads 0.3 everywhere.
		var parts := _blade_world(material, name == "tinted_multimesh", colors, Color(0.3, 1, 1) if name == "tinted_multimesh" else Color.WHITE)
		var img := await _frame()
		out[name] = [snappedf(_blade_x(img, 0.02), 0.001), snappedf(_blade_x(img, 0.7), 0.001)]
		(parts[0] as Node).free()
	var top_lean: float = wind.velocity_at(Vector3.ZERO, 3.0).x * 0.02
	out["painted_expected"] = snappedf(_expected_x(top_lean * 0.5, 0.7), 0.001)
	out["unpainted_expected"] = [snappedf(top_lean, 0.001), snappedf(top_lean, 0.001)]
	out["tinted_expected"] = snappedf(top_lean * 0.3, 0.001)
	# A pusher 0.3 m to the left with a 1 m radius, no wind: the top leans right, push x (1 - smoothstep(0, 1, 0.3)).
	wind.strength = 0.0
	wind.gust_strength = 0.0
	wind._publish()
	for name in ["pushed", "pushed_multimesh", "pushed_above"]:
		var material := _blade_material()
		var origin := Vector3(5, 0, 0) if name == "pushed_multimesh" else Vector3.ZERO
		# pushed_above: the same pusher 2.5 m up (more than twice its radius): no lean.
		material.set_shader_parameter("pushers", PackedVector4Array([Vector4(origin.x - 0.3, 2.5 if name == "pushed_above" else 0.0, 0, 1.0)]))
		material.set_shader_parameter("pusher_count", 1)
		var parts := _blade_world(material, name == "pushed_multimesh")
		var img := await _frame()
		out[name] = [snappedf(_blade_x(img, 0.02), 0.001), snappedf(_blade_x(img, 0.7), 0.001)]
		(parts[0] as Node).free()
	out["push_lean"] = snappedf(0.6 * (1.0 - smoothstep(0.0, 1.0, 0.3)), 0.001)
	out["pushed_expected"] = snappedf(_expected_x(out["push_lean"], 0.7), 0.001)
	return out


# Two layers painted half and half across a 16 m strip with a fade between: red stones with heights in a checker, green
# grass at half height. The share of the strip in a mixed colour, with a narrow and a wide blend_depth.
func _terrain() -> Dictionary:
	var out := {}
	var splat_img := Image.create(64, 4, false, Image.FORMAT_RGBA8)
	for x in 64:
		var u := float(x) / 63.0
		for y in 4:
			splat_img.set_pixel(x, y, Color(1.0 - u, u, 0, 0))
	var stones := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	for y in 32:
		for x in 32:
			stones.set_pixel(x, y, Color(0.8, 0.1, 0.1, 1.0 if ((x / 4) + (y / 4)) % 2 == 0 else 0.0))
	var grass := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	grass.fill(Color(0.1, 0.8, 0.1, 0.5))
	for depth in [0.05, 1.0]:
		var world := _world()
		var sun := DirectionalLight3D.new()
		sun.rotation_degrees = Vector3(-90, 0, 0)
		world.add_child(sun)
		var ground := MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = Vector2(16, 16)
		ground.mesh = plane
		var material := ShaderMaterial.new()
		material.shader = load("res://terrain.gdshader")
		material.set_shader_parameter("layer_0", ImageTexture.create_from_image(stones))
		material.set_shader_parameter("layer_1", ImageTexture.create_from_image(grass))
		material.set_shader_parameter("splat", ImageTexture.create_from_image(splat_img))
		material.set_shader_parameter("splat_area", Vector4(-8, -8, 16, 16))
		material.set_shader_parameter("layer_scale", 0.5)
		material.set_shader_parameter("blend_depth", depth)
		ground.material_override = material
		world.add_child(ground)
		# A rock standing on the ground, its base in the ground's colours: it must compile and draw.
		var rock := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(1, 1, 1)
		rock.mesh = box
		rock.position = Vector3(0, 0.5, 6)
		var rock_material := ShaderMaterial.new()
		rock_material.shader = load("res://rock_blend.gdshader")
		rock_material.set_shader_parameter("layer_0", ImageTexture.create_from_image(stones))
		rock_material.set_shader_parameter("layer_1", ImageTexture.create_from_image(grass))
		rock_material.set_shader_parameter("splat", ImageTexture.create_from_image(splat_img))
		rock_material.set_shader_parameter("splat_area", Vector4(-8, -8, 16, 16))
		rock.material_override = rock_material
		world.add_child(rock)
		var camera := _camera(world, Vector3(0, 10, 0), 8.0)
		camera.rotation_degrees = Vector3(-90, 0, 0)
		var img := await _frame()
		var mixed := 0
		var counted := 0
		var red_side := 0.0
		var green_side := 0.0
		for y in range(img.get_height() / 4, img.get_height() * 3 / 4, 2):
			for x in range(0, img.get_width(), 2):
				var c := img.get_pixel(x, y)
				var share := c.r / maxf(c.r + c.g, 0.001)
				counted += 1
				if share > 0.25 and share < 0.75:
					mixed += 1
		var row := img.get_height() / 2
		red_side = img.get_pixel(2, row).r / maxf(img.get_pixel(2, row).g, 0.001)
		green_side = img.get_pixel(img.get_width() - 3, row).g / maxf(img.get_pixel(img.get_width() - 3, row).r, 0.001)
		out[str(depth)] = {"mixed": snappedf(float(mixed) / counted, 0.0001), "red_side": snappedf(red_side, 0.01), "green_side": snappedf(green_side, 0.01)}
		world.free()
	return out


static func _height(x: float, z: float) -> float:
	return 0.4 * x + 2.0 * sin(z * 0.2)


func _scatter() -> Dictionary:
	var scatter: Script = load("res://scatter.gd")
	var area := Rect2(-32, -32, 64, 64)
	var started := Time.get_ticks_usec()
	var points: PackedVector2Array = scatter.poisson(7, area, 1.5)
	var poisson_ms := (Time.get_ticks_usec() - started) / 1000.0
	var again: PackedVector2Array = scatter.poisson(7, area, 1.5)
	var other: PackedVector2Array = scatter.poisson(8, area, 1.5)
	var closest := INF
	var outside := 0
	for i in points.size():
		if not area.has_point(points[i]):
			outside += 1
		for j in range(i + 1, points.size()):
			closest = minf(closest, points[i].distance_to(points[j]))
	var noise := FastNoiseLite.new()
	noise.seed = 3
	noise.frequency = 0.05
	var rules := {"max_slope_degrees": 25.0, "min_height": -5.0, "max_height": 8.0, "noise": noise, "noise_min": -0.2}
	var plants: Array[Transform3D] = scatter.place(7, points, _height, rules)
	var broken := 0
	for t in plants:
		var normal: Vector3 = scatter.ground_normal(_height, t.origin.x, t.origin.z)
		var slope := rad_to_deg(acos(normal.y))
		if slope > 25.0 or t.origin.y < -5.0 or t.origin.y > 8.0 or noise.get_noise_2d(t.origin.x, t.origin.z) < -0.2 or absf(t.origin.y - _height(t.origin.x, t.origin.z)) > 0.001:
			broken += 1
		var size := t.basis.x.length()
		if size < 0.8 - 0.0001 or size > 1.2 + 0.0001 or absf(t.basis.y.normalized().dot(Vector3.UP) - 1.0) > 0.0001:
			broken += 1
	var leaning: Array[Transform3D] = scatter.place(7, points, _height, {"align_to_slope": true})
	var tilt := rad_to_deg(acos(leaning[0].basis.y.normalized().y))
	var mesh := BoxMesh.new()
	var chunks: Array = scatter.to_multimeshes(plants, mesh, 16.0)
	var instances := 0
	var stray := 0
	for chunk: MultiMeshInstance3D in chunks:
		instances += chunk.multimesh.instance_count
		for i in chunk.multimesh.instance_count:
			var local := chunk.multimesh.get_instance_transform(i).origin
			if local.x < -0.001 or local.x > 16.001 or local.z < -0.001 or local.z > 16.001:
				stray += 1
		chunk.free()
	var first := []
	for i in 3:
		first.append([snappedf(points[i].x, 0.0001), snappedf(points[i].y, 0.0001)])
	var kept := []
	for i in 2:
		var t := plants[i]
		kept.append([snappedf(t.origin.x, 0.0001), snappedf(t.origin.y, 0.0001), snappedf(t.origin.z, 0.0001), snappedf(t.basis.x.x, 0.0001), snappedf(t.basis.x.z, 0.0001)])
	return {"count": points.size(), "same_again": points == again, "other_seed_differs": points != other, "closest": snappedf(closest, 0.0001),
		"outside": outside, "kept": plants.size(), "broken": broken, "tilt_degrees": snappedf(tilt, 0.01), "chunks": chunks.size(), "instances": instances,
		"stray": stray, "first_points": first, "first_kept": kept, "poisson_ms": snappedf(poisson_ms, 0.1)}


func _names() -> Dictionary:
	var missing := []
	for pair in [["BaseMaterial3D", "alpha_antialiasing_mode"], ["BaseMaterial3D", "alpha_antialiasing_edge"], ["BaseMaterial3D", "alpha_scissor_threshold"],
			["BaseMaterial3D", "alpha_hash_scale"], ["BaseMaterial3D", "backlight_enabled"], ["BaseMaterial3D", "backlight"], ["BaseMaterial3D", "cull_mode"],
			["BaseMaterial3D", "distance_fade_mode"], ["BaseMaterial3D", "distance_fade_min_distance"], ["BaseMaterial3D", "distance_fade_max_distance"],
			["GeometryInstance3D", "visibility_range_end"], ["GeometryInstance3D", "visibility_range_end_margin"], ["GeometryInstance3D", "visibility_range_fade_mode"],
			["MultiMesh", "use_colors"], ["MultiMesh", "custom_aabb"], ["Viewport", "msaa_3d"], ["FastNoiseLite", "frequency"]]:
		var names := []
		for property in ClassDB.class_get_property_list(pair[0]):
			names.append(property["name"])
		if not pair[1] in names:
			missing.append(pair[0] + "." + pair[1])
	# Godot 4.8 has no terrain or foliage node: no class names either.
	var engine_terrain := []
	for c in ClassDB.get_class_list():
		if c.containsn("terrain") or c.containsn("foliage") or c.containsn("landscape"):
			engine_terrain.append(c)
	var material := StandardMaterial3D.new()
	var box := MeshInstance3D.new()
	var defaults := {"alpha_antialiasing_mode": material.alpha_antialiasing_mode, "alpha_antialiasing_edge": snappedf(material.alpha_antialiasing_edge, 0.0001),
		"alpha_scissor_threshold": snappedf(material.alpha_scissor_threshold, 0.0001), "alpha_hash_scale": snappedf(material.alpha_hash_scale, 0.0001),
		"backlight": material.backlight.to_html(false), "distance_fade_max_distance": material.distance_fade_max_distance,
		"visibility_range_fade_mode": box.visibility_range_fade_mode, "msaa_3d": ProjectSettings.get_setting("rendering/anti_aliasing/quality/msaa_3d")}
	box.free()
	return {"missing": missing, "engine_terrain": engine_terrain, "defaults": defaults}


func _initialize() -> void:
	var out := {"renderer": RenderingServer.get_current_rendering_method()}
	wind = load("res://wind.gd").new()
	root.add_child(wind)
	await process_frame
	wind.set_process(false)
	wind.strength = 0.0
	wind.gust_strength = 0.0
	wind._publish()
	foliage_shader = load("res://foliage.gdshader")
	out["alpha"] = await _alpha()
	out["backlight"] = await _backlight()
	out["fades"] = await _fades()
	out["sway"] = await _sway()
	out["terrain"] = await _terrain()
	out["scatter"] = _scatter()
	out["names"] = _names()
	print("FOLIAGE ", JSON.stringify(out))
	wind.free()
	quit()
