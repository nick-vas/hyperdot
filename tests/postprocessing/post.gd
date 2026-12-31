extends SceneTree
# Measures what godot-shaders-vfx's post-processing.md quotes (#414), on whatever renderer it is started with:
# tonemapping, exposure, glow, grading and LUTs, the physical camera's field of view, anti-aliasing and scaling, depth of
# field, the screen-shader and dynamic resolution templates, a Compositor effect, and Godot's defaults for the classes art
# reads. With "-- --units" (and physical light units on) only the lux and camera-stop table. tests/Test-PostProcessing.ps1
# runs it under Forward+, Mobile and Compatibility and checks the numbers. Prints one line, "POST <json>". Pixels are read
# back as displayed: 8-bit sRGB, after tonemapping.
#
# The scene value the tonemapper is given comes from a matte card facing a sun: albedo times the sun's energy, so 0.18
# is an 18% grey card in a sun of energy 1 and 4.0 a white card in a sun of 4. That is the same on every renderer; an
# unshaded shader's ALBEDO is not (_unshaded).

var world: Node3D
var environment: Environment
var camera: Camera3D
var sun: DirectionalLight3D
var overlay: CanvasLayer

func _init() -> void:
	_run.call_deferred()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _picture(settle := 6) -> Image:
	await _frames(settle)
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

func _timed(frames: int) -> float:
	await _frames(10)
	var start := Time.get_ticks_usec()
	await _frames(frames)
	return (Time.get_ticks_usec() - start) / 1000.0 / frames

func _byte(v: float) -> int:
	return int(round(v * 255.0))

func _rgb(c: Color) -> Array:
	return [_byte(c.r), _byte(c.g), _byte(c.b)]

func _centre(image: Image) -> Color:
	return image.get_pixel(image.get_width() / 2, image.get_height() / 2)

# A black world with a camera looking down -Z and a sun shining the same way (onto a card facing the camera).
func _reset() -> void:
	if world != null:
		world.free()
	if overlay != null:
		overlay.free()
		overlay = null
	world = Node3D.new()
	root.add_child(world)
	environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color.BLACK
	var holder := WorldEnvironment.new()
	holder.environment = environment
	world.add_child(holder)
	camera = Camera3D.new()
	world.add_child(camera)
	camera.make_current()
	sun = DirectionalLight3D.new()
	world.add_child(sun)
	root.msaa_3d = Viewport.MSAA_DISABLED
	root.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	root.use_taa = false
	root.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	root.scaling_3d_scale = 1.0

# A matte card facing the camera, of scene value `colour` (linear, brighter than 1 allowed): its albedo is the hue and
# the sun's energy the brightness. One lit card per scene.
func _card(colour: Color, distance := 2.0, size := 40.0) -> MeshInstance3D:
	var card := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = Vector2(size, size)
	card.mesh = mesh
	var material := StandardMaterial3D.new()
	material.roughness = 1.0
	material.metallic_specular = 0.0
	card.material_override = material
	card.position = Vector3(0, 0, -distance)
	world.add_child(card)
	_set_value(card, colour)
	return card

func _set_value(card: MeshInstance3D, colour: Color) -> void:
	var scale := maxf(colour.r, maxf(colour.g, colour.b))
	scale = maxf(scale, 0.000001)
	# albedo_color is a source_color: given sRGB-encoded.
	(card.material_override as StandardMaterial3D).albedo_color = Color(colour.r / scale, colour.g / scale, colour.b / scale).linear_to_srgb()
	sun.light_energy = scale

# A custom unshaded shader writing ALBEDO = 0.5: Forward+ and Mobile take it as linear (188 displayed), Compatibility
# as already encoded (128).
func _unshaded() -> int:
	_reset()
	var card := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = Vector2(40, 40)
	card.mesh = mesh
	var shader := Shader.new()
	shader.code = "shader_type spatial;\nrender_mode unshaded;\nvoid fragment() { ALBEDO = vec3(0.5); }\n"
	var material := ShaderMaterial.new()
	material.shader = shader
	card.material_override = material
	card.position = Vector3(0, 0, -2)
	world.add_child(card)
	return _byte(_centre(await _picture()).r)

# Tonemapping: what each tonemapper makes of grey at a range of scene values, and of a saturated red made bright.
func _tonemap() -> Dictionary:
	var out := {}
	var levels := [0.05, 0.18, 0.5, 1.0, 2.0, 4.0, 16.0]
	var names := ["linear", "reinhard", "filmic", "aces", "agx"]
	_reset()
	var card := _card(Color.WHITE)
	for mode in 5:
		environment.tonemap_mode = mode
		var row := []
		for level in levels:
			_set_value(card, Color(level, level, level))
			row.append(_byte(_centre(await _picture()).r))
		var red := []
		for level in [1.0, 8.0]:
			_set_value(card, Color(level, 0.05 * level, 0.05 * level))
			red.append(_rgb(_centre(await _picture())))
		out[names[mode]] = {"grey": row, "red": red}
	# Reinhard, filmic and ACES again with tonemap_white raised from Godot's default 1 to 6, and the scene value 6 itself.
	environment.tonemap_white = 6.0
	for mode in [Environment.TONE_MAPPER_REINHARDT, Environment.TONE_MAPPER_FILMIC, Environment.TONE_MAPPER_ACES]:
		environment.tonemap_mode = mode
		var row := []
		for level in levels + [6.0]:
			_set_value(card, Color(level, level, level))
			row.append(_byte(_centre(await _picture()).r))
		out[names[mode]]["white_6"] = row
	environment.tonemap_white = 1.0
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	var agx := {}
	for setting in [[16.29, 1.25], [4.0, 1.25], [16.29, 1.0], [16.29, 1.5]]:
		environment.tonemap_agx_white = setting[0]
		environment.tonemap_agx_contrast = setting[1]
		var row := []
		for level in [0.18, 1.0, 4.0]:
			_set_value(card, Color(level, level, level))
			row.append(_byte(_centre(await _picture()).r))
		agx["%s/%s" % setting] = row
	out["agx"]["settings"] = agx
	return out

# Exposure on an 18% grey card in a sun of energy 1: tonemap_exposure, CameraAttributesPractical, and the physical camera
# with physical light units off (the project default).
func _exposure() -> Dictionary:
	var out := {}
	_reset()
	_card(Color(0.18, 0.18, 0.18))
	var reads := func() -> int:
		return _byte(_centre(await _picture()).r)
	out["base"] = await reads.call()
	environment.tonemap_exposure = 2.0
	out["tonemap_exposure_2"] = await reads.call()
	environment.tonemap_exposure = 1.0
	var practical := CameraAttributesPractical.new()
	practical.exposure_multiplier = 2.0
	camera.attributes = practical
	out["multiplier_2"] = await reads.call()
	practical.exposure_multiplier = 1.0
	practical.exposure_sensitivity = 200.0
	out["practical_iso_200"] = await reads.call()
	var physical := CameraAttributesPhysical.new()
	camera.attributes = physical
	out["physical_default"] = await reads.call()
	physical.exposure_aperture = 8.0
	out["physical_f8"] = await reads.call()
	physical.exposure_aperture = 16.0
	physical.exposure_shutter_speed = 25.0
	out["physical_1_25"] = await reads.call()
	return out

# With physical light units on (read at startup: the test starts this run with an override.cfg): a sun in lux and the
# physical camera's aperture, shutter and sensitivity.
func _units() -> Dictionary:
	var out := {}
	_reset()
	# A real grey albedo: _card's colour puts the brightness into the sun's energy and keeps the albedo white.
	var card := _card(Color.WHITE)
	(card.material_override as StandardMaterial3D).albedo_color = Color(0.18, 0.18, 0.18).linear_to_srgb()
	sun.light_energy = 1.0
	var physical := CameraAttributesPhysical.new()
	camera.attributes = physical
	var reads := func() -> int:
		return _byte(_centre(await _picture()).r)
	for lux in [100000.0, 10000.0, 1000.0]:
		sun.light_intensity_lux = lux
		out["sun_%d_f16" % lux] = await reads.call()
	sun.light_intensity_lux = 1000.0
	physical.exposure_aperture = 8.0
	out["sun_1000_f8"] = await reads.call()
	physical.exposure_aperture = 16.0
	physical.exposure_shutter_speed = 25.0
	out["sun_1000_f16_1_25"] = await reads.call()
	physical.exposure_shutter_speed = 100.0
	physical.exposure_sensitivity = 400.0
	out["sun_1000_f16_iso400"] = await reads.call()
	physical.exposure_sensitivity = 100.0
	camera.attributes = null
	out["sun_1000_no_attributes"] = await reads.call()
	camera.attributes = CameraAttributesPractical.new()
	out["sun_1000_practical"] = await reads.call()
	return out

# A StandardMaterial3D giving off light at energy 0.5, unlit.
func _emission_half() -> int:
	var card := _card(Color.WHITE, 1.9, 0.2)
	sun.light_energy = 0.0
	var material: StandardMaterial3D = card.material_override
	material.albedo_color = Color.BLACK
	material.emission_enabled = true
	material.emission = Color.WHITE
	material.emission_energy_multiplier = 0.5
	var shown := _byte(_centre(await _picture()).r)
	card.free()
	sun.light_energy = 4.0
	return shown

# Glow at Godot's defaults: a small card of scene value 4 on black, lit by a sun of 4, then of 8, and then giving off light at
# energy 4 instead, then as an unshaded shader whose ALBEDO is 4, one of 2, and one with EMISSION 4 only; the light beside it, 8 to 40 pixels from its centre (it is 12 pixels across), glow off and on.
func _glow() -> Dictionary:
	var out := {}
	_reset()
	var card := _card(Color(4, 4, 4), 2.0, 0.2)
	var codes := {"unshaded": "ALBEDO = vec3(4.0);", "unshaded_2": "ALBEDO = vec3(2.0);", "unshaded_emission": "ALBEDO = vec3(0.0); EMISSION = vec3(4.0);"}
	out["emission_half"] = await _emission_half()
	for source in ["lit", "lit_8", "emissive"] + codes.keys():
		if source == "lit_8":
			sun.light_energy = 8.0
		if source == "emissive":
			sun.light_energy = 0.0
			var material: StandardMaterial3D = card.material_override
			material.albedo_color = Color.BLACK
			material.emission_enabled = true
			material.emission = Color.WHITE
			material.emission_energy_multiplier = 4.0
		elif codes.has(source):
			var shader := Shader.new()
			shader.code = "shader_type spatial;\nrender_mode unshaded;\nvoid fragment() { %s }\n" % codes[source]
			var unshaded := ShaderMaterial.new()
			unshaded.shader = shader
			card.material_override = unshaded
		environment.glow_enabled = false
		var off := await _picture()
		environment.glow_enabled = true
		var on := await _picture(12)
		var profile := {"centre": _byte(_centre(on).r)}
		for d in [8, 12, 16, 24, 40]:
			var at := Vector2i(on.get_width() / 2 + d, on.get_height() / 2)
			profile[str(d)] = [_byte(off.get_pixelv(at).r), _byte(on.get_pixelv(at).r)]
		out[source] = profile
	return out

# Adjustments and a colour-correction LUT.
func _grading() -> Dictionary:
	var out := {}
	_reset()
	var card := _card(Color(0.214, 0.214, 0.214))
	out["base"] = _byte(_centre(await _picture()).r)
	environment.adjustment_enabled = true
	environment.adjustment_brightness = 1.5
	out["brightness_1_5"] = _byte(_centre(await _picture()).r)
	environment.adjustment_brightness = 1.0
	environment.adjustment_saturation = 0.0
	_set_value(card, Color(0.8, 0.4, 0.1))
	out["saturation_0"] = _rgb(_centre(await _picture()))
	environment.adjustment_saturation = 1.0
	# A 1D LUT that inverts: white to black left to right.
	var gradient := Gradient.new()
	gradient.set_color(0, Color.WHITE)
	gradient.set_color(1, Color.BLACK)
	var lut := GradientTexture1D.new()
	lut.gradient = gradient
	lut.width = 256
	environment.adjustment_color_correction = lut
	_set_value(card, Color(0.214, 0.214, 0.214))
	out["lut_1d_invert"] = _rgb(_centre(await _picture()))
	# A 3D LUT, 16 cubed, that swaps red and blue: made in code here; a game makes one in an image editor from a neutral LUT.
	var images: Array[Image] = []
	for z in 16:
		var slice := Image.create(16, 16, false, Image.FORMAT_RGB8)
		for y in 16:
			for x in 16:
				slice.set_pixel(x, y, Color(z / 15.0, y / 15.0, x / 15.0))
		images.append(slice)
	var cube := ImageTexture3D.new()
	cube.create(Image.FORMAT_RGB8, 16, 16, 16, false, images)
	environment.adjustment_color_correction = cube
	_set_value(card, Color(0.8, 0.4, 0.1))
	out["lut_3d_swap"] = _rgb(_centre(await _picture()))
	# The kit's neutral LUT (templates/post/neutral_lut_32.png, imported as a Texture3D of 32 horizontal slices) changes nothing.
	var neutral: Texture3D = load("res://neutral_lut_32.png")
	out["neutral_depth"] = neutral.get_depth()
	environment.adjustment_color_correction = neutral
	out["neutral_lut"] = _rgb(_centre(await _picture()))
	environment.adjustment_color_correction = null
	environment.adjustment_enabled = false
	out["no_lut"] = _rgb(_centre(await _picture()))
	return out

# The physical camera sets the field of view from the focal length: the vertical angle Godot gives 35 mm and 50 mm, and
# the sensor height that implies (there is no sensor size property).
func _focal() -> Dictionary:
	var out := {}
	_reset()
	var physical := CameraAttributesPhysical.new()
	camera.attributes = physical
	for focal in [35.0, 50.0]:
		physical.frustum_focal_length = focal
		await _frames(2)
		var projection := camera.get_camera_projection()
		var fov := rad_to_deg(2.0 * atan(1.0 / projection.y.y))
		out[str(int(focal))] = {"fov": snappedf(fov, 0.01), "sensor_mm": snappedf(2.0 * focal * tan(deg_to_rad(fov * 0.5)), 0.01)}
	out["camera_fov_property"] = camera.fov
	return out

# Anti-aliasing and 3D scaling: a white card turned 10 degrees on black, so its edges step across pixels. The share of
# edge pixels that are neither black nor white: 0 is a hard staircase.
func _edges() -> Dictionary:
	var out := {}
	_reset()
	var box := _card(Color.WHITE, 2.0, 1.2)
	box.rotation_degrees = Vector3(0, 0, 10)
	var soft := func() -> float:
		var image: Image = await _picture(12)
		var edge := 0
		var between := 0
		for y in range(2, image.get_height() - 2):
			for x in range(2, image.get_width() - 2):
				var lo := 1.0
				var hi := 0.0
				for dy in [-2, 2]:
					for dx in [-2, 2]:
						var n := image.get_pixel(x + dx, y + dy).r
						lo = minf(lo, n)
						hi = maxf(hi, n)
				if hi - lo > 0.5:
					edge += 1
					var v := image.get_pixel(x, y).r
					if v > 0.06 and v < 0.94:
						between += 1
		return snappedf(float(between) / maxf(edge, 1.0), 0.001)
	out["none"] = await soft.call()
	root.msaa_3d = Viewport.MSAA_4X
	out["msaa_4x"] = await soft.call()
	root.msaa_3d = Viewport.MSAA_DISABLED
	root.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	out["fxaa"] = await soft.call()
	root.screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA
	out["smaa"] = await soft.call()
	root.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	root.use_taa = true
	out["taa"] = await soft.call()
	root.use_taa = false
	root.scaling_3d_scale = 0.5
	out["bilinear_0_5"] = await soft.call()
	root.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
	out["fsr1_0_5"] = await soft.call()
	root.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
	out["fsr2_0_5"] = await soft.call()
	root.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	root.scaling_3d_scale = 1.0
	return out

# Depth of field: a fine black and white checker 30 m away; blur shows as less contrast between neighbouring pixels.
func _dof() -> Dictionary:
	_reset()
	var card := _card(Color.WHITE, 30.0)
	var image := Image.create(64, 64, false, Image.FORMAT_RGB8)
	for y in 64:
		for x in 64:
			image.set_pixel(x, y, Color.WHITE if (x + y) % 2 == 0 else Color.BLACK)
	var material: StandardMaterial3D = card.material_override
	material.albedo_texture = ImageTexture.create_from_image(image)
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.uv1_scale = Vector3(4, 4, 1)
	var contrast := func() -> float:
		var picture: Image = await _picture(8)
		var total := 0.0
		var cx := picture.get_width() / 2
		var cy := picture.get_height() / 2
		for y in range(cy - 10, cy + 10):
			for x in range(cx - 10, cx + 10):
				total += absf(picture.get_pixel(x, y).r - picture.get_pixel(x + 1, y).r)
		return snappedf(total / 400.0, 0.001)
	var off: float = await contrast.call()
	var attributes := CameraAttributesPractical.new()
	attributes.dof_blur_far_enabled = true
	attributes.dof_blur_far_distance = 10.0
	attributes.dof_blur_amount = 0.5
	camera.attributes = attributes
	var on: float = await contrast.call()
	return {"off": off, "far_on": on}

# Two screen shaders stacked, a vignette (0.35) then grain at amount 0 (so it changes nothing itself): the corner of the
# 127 grey, with both in one CanvasLayer and with each in its own (the vignette below, at layer -2).
func _stack() -> Dictionary:
	var out := {}
	_reset()
	_card(Color(0.214, 0.214, 0.214))
	for arrangement in ["one_layer", "two_layers"]:
		var layers: Array[CanvasLayer] = []
		for i in 2:
			if i == 0 or arrangement == "two_layers":
				var layer := CanvasLayer.new()
				layer.layer = -2 + i
				root.add_child(layer)
				layers.append(layer)
			var rect := ColorRect.new()
			rect.set_anchors_preset(Control.PRESET_FULL_RECT)
			rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var material := ShaderMaterial.new()
			material.shader = load("res://vignette.gdshader" if i == 0 else "res://film_grain.gdshader")
			if i == 1:
				material.set_shader_parameter("amount", 0.0)
			rect.material = material
			layers[-1].add_child(rect)
		out[arrangement] = _byte((await _picture()).get_pixel(0, 0).r)
		for layer in layers:
			layer.free()
	return out

func _screen(shader_file: String, parameters: Dictionary) -> ShaderMaterial:
	if overlay != null:
		overlay.free()
	overlay = CanvasLayer.new()
	overlay.layer = -1
	root.add_child(overlay)
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var material := ShaderMaterial.new()
	material.shader = load(shader_file)
	for key in parameters:
		material.set_shader_parameter(key, parameters[key])
	rect.material = material
	overlay.add_child(rect)
	return material

# The screen-shader templates on a flat grey, and on a vertical line for the aberration and the sharpening, each with
# the frame time it adds (on Mesa's software renderer a CPU time, not a GPU's).
func _shaders() -> Dictionary:
	var out := {}
	_reset()
	var card := _card(Color(0.214, 0.214, 0.214))  # 128 of 255 displayed under linear tonemapping
	var flat := await _picture()
	out["flat"] = _byte(_centre(flat).r)
	var w := flat.get_width()
	var h := flat.get_height()
	var base_ms := await _timed(60)
	# Vignette: everything inside the radius untouched, the corners at 1 - strength.
	_screen("res://vignette.gdshader", {"strength": 0.35, "radius": 0.5})
	var vignette := await _picture()
	out["vignette"] = {"centre": _byte(_centre(vignette).r), "corner": _byte(vignette.get_pixel(0, 0).r), "inside": _byte(vignette.get_pixel(w / 2 + w / 8, h / 2).r),
		"edge_mid": _byte(vignette.get_pixel(w - 1, h / 2).r), "ms": snappedf(await _timed(60) - base_ms, 0.01)}
	# Grain: mean kept, deviation as set on mid grey, smaller toward black, new grain over time, still at rate 0.
	var grain := _screen("res://film_grain.gdshader", {"amount": 0.04, "midtone_response": 0.6, "size": 1.0, "rate": 24.0})
	var first := await _picture()
	var stats := func(image: Image) -> Array:
		var sum := 0.0
		var squares := 0.0
		var n := 0
		for y in range(0, image.get_height(), 2):
			for x in range(0, image.get_width(), 2):
				var v := image.get_pixel(x, y).r
				sum += v
				squares += v * v
				n += 1
		var mean := sum / n
		return [snappedf(mean * 255.0, 0.01), snappedf(sqrt(maxf(squares / n - mean * mean, 0.0)), 0.0001)]
	var mid: Array = stats.call(first)
	await create_timer(0.15).timeout
	var second := await _picture()
	var changed := 0
	for y in range(0, h, 4):
		for x in range(0, w, 4):
			if first.get_pixel(x, y).r != second.get_pixel(x, y).r:
				changed += 1
	grain.set_shader_parameter("rate", 0.0)
	var held_a := await _picture()
	await create_timer(0.15).timeout
	var held_b := await _picture()
	var grain_ms := await _timed(60) - base_ms
	grain.set_shader_parameter("rate", 24.0)
	_set_value(card, Color(0.02, 0.02, 0.02))
	grain.set_shader_parameter("amount", 0.0)
	var dark_flat := _byte(_centre(await _picture()).r)
	grain.set_shader_parameter("amount", 0.04)
	var dark: Array = stats.call(await _picture())
	out["grain"] = {"mid_mean": mid[0], "mid_sd": mid[1], "dark_flat": dark_flat, "dark_mean": dark[0], "dark_sd": dark[1],
		"changed": snappedf(changed / float((w / 4) * (h / 4)), 0.01), "held_still": held_a.get_data() == held_b.get_data(), "ms": snappedf(grain_ms, 0.01)}
	_set_value(card, Color(0.214, 0.214, 0.214))
	_screen("res://sharpen.gdshader", {"amount": 0.5})
	out["sharpen"] = {"flat": _byte(_centre(await _picture()).r), "ms": snappedf(await _timed(60) - base_ms, 0.01)}
	# A vertical line 3 pixels wide, three quarters of the way across, on black.
	_reset()
	var pixels_per_metre := (h / 2.0) / (2.0 * tan(deg_to_rad(camera.fov * 0.5)))
	var line := _card(Color(0.214, 0.214, 0.214), 2.0, 1.0)
	line.scale = Vector3(3.0 / pixels_per_metre, 4.0, 1.0)
	line.position.x = (w / 4.0) / pixels_per_metre
	var before := await _picture()
	var centroid := func(image: Image, channel: int) -> float:
		var at := 0.0
		var total := 0.0
		for x in range(w / 2, w):
			var v: float = image.get_pixel(x, h / 2)[channel]
			total += v
			at += v * x
		return snappedf(at / maxf(total, 0.0001), 0.01)
	var brightest := func(image: Image) -> int:
		var best := 0.0
		for x in range(w / 2, w):
			best = maxf(best, image.get_pixel(x, h / 2).r)
		return _byte(best)
	_screen("res://sharpen.gdshader", {"amount": 0.5})
	var sharpened := await _picture()
	out["sharpen"]["line_peak"] = [brightest.call(before), brightest.call(sharpened)]
	_screen("res://chromatic_aberration.gdshader", {"pixels": 4.0})
	var after := await _picture()
	out["aberration"] = {"line": centroid.call(before, 0), "red": centroid.call(after, 0), "green": centroid.call(after, 1), "blue": centroid.call(after, 2),
		"ms": snappedf(await _timed(60) - base_ms, 0.01)}
	out["base_ms"] = snappedf(base_ms, 0.01)
	return out

# Dynamic resolution: next_scale against a GPU whose cost grows with the pixels (scale squared), from full scale and
# from the floor; then the node itself, live, with a budget no frame meets and then one every frame meets.
func _dynamic() -> Dictionary:
	var out := {}
	var node: Node = load("res://dynamic_resolution.gd").new()
	for case in [["heavy_from_1", 25.0, 1.0], ["heavy_from_0_5", 25.0, 0.5], ["light_from_0_5", 10.0, 0.5], ["too_heavy", 100.0, 1.0]]:
		var scale: float = case[2]
		var path := [scale]
		for i in 30:
			scale = node.next_scale(scale, case[1] * scale * scale)
			path.append(scale)
		out[case[0]] = path
	# Outside its limits (a settings menu set 0.4 or 1.2): over budget it does not rise to the floor, under it it does not
	# fall to the ceiling.
	out["outside"] = [node.next_scale(0.4, 1000.0), node.next_scale(1.2, 0.0), node.next_scale(0.4, 0.0), node.next_scale(1.2, 1000.0)]
	node.free()
	_reset()
	_card(Color.WHITE)
	var live: Node = load("res://dynamic_resolution.gd").new()
	live.window = 3
	live.budget_ms = 0.0001
	world.add_child(live)
	await _frames(60)
	out["live_over_budget"] = snappedf(root.scaling_3d_scale, 0.0001)
	live.budget_ms = 100000.0
	await _frames(60)
	out["live_under_budget"] = snappedf(root.scaling_3d_scale, 0.0001)
	root.scaling_3d_scale = 1.0
	return out

# A CompositorEffect, the hook for effects Godot lacks (motion blur, lens flare): how many times its render callback ran
# in 30 frames, and whether it could get the scene's colour buffer there.
const COUNTING := "extends CompositorEffect\nvar calls := 0\nvar buffers := 0\nfunc _render_callback(_type: int, data: RenderData) -> void:\n\tcalls += 1\n\tvar buffers_now := data.get_render_scene_buffers() as RenderSceneBuffersRD\n\tif buffers_now != null and buffers_now.get_color_layer(0).is_valid():\n\t\tbuffers += 1\n"

func _compositor() -> Dictionary:
	_reset()
	_card(Color(0.5, 0.5, 0.5))
	var script := GDScript.new()
	script.source_code = COUNTING
	script.reload()
	var effect: CompositorEffect = script.new()
	effect.effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	var compositor := Compositor.new()
	compositor.compositor_effects = [effect]
	camera.compositor = compositor
	await _frames(30)
	return {"calls": effect.get("calls"), "buffers": effect.get("buffers")}

# Godot's defaults for the classes art's Grading table fills in (Art.ps1's ArtGradingDefaults), named as shot records
# them: enums by their lower-case name, floats snapped to 1e-6.
func _defaults() -> Dictionary:
	var out := {}
	for object in [Environment.new(), CameraAttributesPractical.new(), CameraAttributesPhysical.new()]:
		var values := {}
		for property in object.get_property_list():
			if not (int(property["usage"]) & PROPERTY_USAGE_STORAGE):
				continue
			var value = object.get(property["name"])
			if typeof(value) == TYPE_FLOAT:
				value = snappedf(value, 0.000001)
			elif typeof(value) == TYPE_INT and int(property["hint"]) == PROPERTY_HINT_ENUM:
				value = str(property["hint_string"]).split(",")[value].split(":")[0].strip_edges().to_lower()
			elif typeof(value) == TYPE_COLOR:
				# As shot.gd records a colour, and art's defaults hold it.
				value = "#" + (value as Color).to_html((value as Color).a < 1.0).to_upper()
			elif typeof(value) not in [TYPE_BOOL, TYPE_INT]:
				continue
			values[property["name"]] = value
		out[object.get_class()] = values
	# Project settings the skill quotes: SMAA's edge threshold, and which scaling modes each platform's setting offers.
	var hints := {}
	for property in ProjectSettings.get_property_list():
		hints[property["name"]] = str(property.get("hint_string", ""))
	out["settings"] = {"smaa_edge_detection_threshold": snappedf(ProjectSettings.get_setting("rendering/anti_aliasing/quality/smaa_edge_detection_threshold"), 0.000001),
		"fsr_sharpness": snappedf(ProjectSettings.get_setting("rendering/scaling_3d/fsr_sharpness"), 0.000001),
		"modes": hints.get("rendering/scaling_3d/mode", ""), "modes_macos": hints.get("rendering/scaling_3d/mode.macos", ""), "modes_ios": hints.get("rendering/scaling_3d/mode.ios", "")}
	return out

# Frame times: what the measured render time calls give on this renderer.
func _timing() -> Dictionary:
	_reset()
	_card(Color.WHITE)
	var rid := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	await _frames(20)
	return {"gpu_ms": snappedf(RenderingServer.viewport_get_measured_render_time_gpu(rid), 0.001), "cpu_ms": snappedf(RenderingServer.viewport_get_measured_render_time_cpu(rid), 0.001)}

func _run() -> void:
	Engine.max_fps = 0
	var report := {"renderer": RenderingServer.get_current_rendering_method()}
	if "--units" in OS.get_cmdline_user_args():
		report["units"] = await _units()
		print("POST " + JSON.stringify(report))
		quit()
		return
	report["defaults"] = _defaults()
	report["unshaded"] = await _unshaded()
	report["tonemap"] = await _tonemap()
	report["exposure"] = await _exposure()
	report["glow"] = await _glow()
	report["grading"] = await _grading()
	report["focal"] = await _focal()
	report["edges"] = await _edges()
	report["dof"] = await _dof()
	report["shaders"] = await _shaders()
	report["stack"] = await _stack()
	report["dynamic"] = await _dynamic()
	report["compositor"] = await _compositor()
	report["timing"] = await _timing()
	print("POST " + JSON.stringify(report))
	quit()
