# Counts the draw calls behind the performance skill's batching tables (rendering.md §3, #419) on the renderer Godot was
# started with, then draws a lit 3D scene for 5 seconds so a --gpu-profile run prints its passes (§2). Prints one line,
# "PERF <json>". Run by tests/Test-PerformanceSkill.ps1.
extends SceneTree

const BOXES := 24
const SPRITES := 100


func _initialize() -> void:
	var report := {"renderer": RenderingServer.get_current_rendering_method()}
	report["item_buffer_size"] = int(ProjectSettings.get_setting("rendering/2d/batching/item_buffer_size"))
	report["3d"] = await _three_d()
	report["2d"] = await _two_d()
	await _profiled_scene()
	print("PERF " + JSON.stringify(report))
	quit()


func _draw_calls() -> int:
	for i in 10:
		await process_frame
	return int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))


func _three_d() -> Dictionary:
	var out := {}
	var camera := Camera3D.new()
	camera.position = Vector3(0, 0, 12)
	root.add_child(camera)
	var holder := Node3D.new()
	root.add_child(holder)
	var mesh := BoxMesh.new()
	var shared := StandardMaterial3D.new()
	for arrangement in ["own", "shared", "multimesh"]:
		for child in holder.get_children():
			child.free()
		if arrangement == "multimesh":
			var multimesh := MultiMesh.new()
			multimesh.transform_format = MultiMesh.TRANSFORM_3D
			multimesh.mesh = mesh
			multimesh.instance_count = BOXES
			for i in BOXES:
				multimesh.set_instance_transform(i, Transform3D(Basis(), _place(i)))
			var instance := MultiMeshInstance3D.new()
			instance.multimesh = multimesh
			instance.material_override = shared
			holder.add_child(instance)
		else:
			for i in BOXES:
				var box := MeshInstance3D.new()
				box.mesh = mesh if arrangement == "shared" else BoxMesh.new()
				if arrangement == "shared":
					box.material_override = shared
				else:
					var material := StandardMaterial3D.new()
					material.albedo_color = Color.from_hsv(float(i) / BOXES, 0.8, 0.9)
					box.material_override = material
				box.position = _place(i)
				holder.add_child(box)
		out[arrangement] = await _draw_calls()
	holder.free()
	camera.free()
	return out


func _place(i: int) -> Vector3:
	return Vector3((i % 6) * 1.5 - 3.75, (i / 6) * 1.5 - 2.25, 0.0)


func _two_d() -> Dictionary:
	var out := {}
	var holder := Node2D.new()
	root.add_child(holder)
	var textures: Array[Texture2D] = []
	for t in 10:
		var image := Image.create(8, 8, false, Image.FORMAT_RGBA8)
		image.fill(Color.from_hsv(t / 10.0, 1.0, 1.0))
		textures.append(ImageTexture.create_from_image(image))
	for arrangement in ["one_texture", "ten_alternating", "ten_grouped", "own_materials"]:
		for child in holder.get_children():
			child.free()
		for i in SPRITES:
			var sprite := Sprite2D.new()
			var t := 0
			if arrangement == "ten_alternating":
				t = i % 10
			elif arrangement == "ten_grouped":
				t = i / 10
			sprite.texture = textures[t]
			if arrangement == "own_materials":
				sprite.material = CanvasItemMaterial.new()
			sprite.position = Vector2(10 + (i % 20) * 15, 10 + (i / 20) * 15)
			holder.add_child(sprite)
		out[arrangement] = await _draw_calls()
	holder.free()
	return out


# 24 lit boxes with shadows, one see-through, and a label: work for every pass the skill names.
func _profiled_scene() -> void:
	var camera := Camera3D.new()
	camera.position = Vector3(0, 0, 9)
	root.add_child(camera)
	var sun := DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.rotation = Vector3(-0.8, 0.4, 0.0)
	root.add_child(sun)
	for i in BOXES:
		var box := MeshInstance3D.new()
		box.mesh = BoxMesh.new()
		var material := StandardMaterial3D.new()
		material.albedo_color = Color.from_hsv(float(i) / BOXES, 0.8, 0.9, 0.5 if i == 0 else 1.0)
		if i == 0:
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		box.material_override = material
		box.position = _place(i)
		root.add_child(box)
	var label := Label.new()
	label.text = "profile"
	root.add_child(label)
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < 5000:
		await process_frame
