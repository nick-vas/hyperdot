extends Node3D
# The foliage page's shot pair (#413): five blades (foliage.gdshader) in a steady wind with gusts, seen from the side.
# tests/Test-Foliage.ps1 takes two shots of it 60 frames apart (shot -Frames 10 and -Frames 70) and checks that the
# tops moved and the roots did not.


func _ready() -> void:
	var wind: Node = load("res://wind.gd").new()
	wind.direction_degrees = 90.0
	wind.strength = 4.0
	wind.gust_strength = 6.0
	add_child(wind)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var holder := WorldEnvironment.new()
	holder.environment = env
	add_child(holder)
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.08, 1.0)
	mesh.center_offset = Vector3(0, 0.5, 0)
	var material := ShaderMaterial.new()
	material.shader = load("res://foliage.gdshader")
	material.set_shader_parameter("albedo", Color(0.4, 0.9, 0.3))
	material.set_shader_parameter("sway", 0.03)
	mesh.material = material
	for i in 5:
		var blade := MeshInstance3D.new()
		blade.mesh = mesh
		blade.position = Vector3(-2.0 + i, 0, 0)
		add_child(blade)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 1.5
	camera.position = Vector3(0, 0.6, 3)
	add_child(camera)
	camera.make_current()
	var sun := DirectionalLight3D.new()
	add_child(sun)
