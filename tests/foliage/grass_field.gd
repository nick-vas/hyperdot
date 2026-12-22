extends Node3D
# The foliage page's grass recipe (#413): grass blades (foliage.gdshader, two triangles each) over a 128 m square, in
# MultiMesh chunks of 16 m (scatter.gd) that stop drawing past 60 m, swaying with the Wind; the camera at eye height.
# Run by tests/Test-Foliage.ps1 as
#   hyperdot.ps1 bench -Scene res://grass_field.tscn -Sweep count=10000,40000,160000 -Expect monitor:foliage/blades=sweep
# so the game gets --count=N, the number of blades. bench's primitives and draw calls say what each costs.


func _ready() -> void:
	var count := 10000
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--count="):
			count = int(arg.substr(8))
	# The Wind declares the globals the shader reads before the material loads.
	add_child(load("res://wind.gd").new())
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.08, 0.5)
	mesh.center_offset = Vector3(0, 0.25, 0)
	var material := ShaderMaterial.new()
	material.shader = load("res://foliage.gdshader")
	material.set_shader_parameter("albedo", Color(0.3, 0.6, 0.2))
	material.set_shader_parameter("plant_height", 0.5)
	mesh.material = material
	# A jittered grid from a seed: as even as Poisson-disc spacing and quicker for 160,000 blades.
	var rng := RandomNumberGenerator.new()
	rng.seed = 413
	var side := ceili(sqrt(float(count)))
	var step := 128.0 / side
	var blades: Array[Transform3D] = []
	for i in count:
		var x := -64.0 + (i % side + rng.randf()) * step
		var z := -64.0 + (i / side + rng.randf()) * step
		blades.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU), Vector3(x, 0.0, z)))
	var planted := 0
	for chunk: MultiMeshInstance3D in load("res://scatter.gd").to_multimeshes(blades, mesh, 16.0):
		chunk.visibility_range_end = 60.0
		planted += chunk.multimesh.instance_count
		add_child(chunk)
	# The blades planted, not the flag's text: a run that ignored --count fails.
	Performance.add_custom_monitor(&"foliage/blades", func() -> int: return planted)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(128, 128)
	ground.mesh = plane
	add_child(ground)
	var camera := Camera3D.new()
	camera.position = Vector3(0, 1.7, 30)
	camera.rotation_degrees = Vector3(-8, 0, 0)
	add_child(camera)
	camera.make_current()
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -30, 0)
	add_child(sun)
