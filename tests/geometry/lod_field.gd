extends Node3D
# The LOD bench recipe of the asset-pipeline skill (#410): 64 dense spheres (16,640 triangles each, with the LODs Godot
# generates on import) from 6 to 160 m away, the camera still. Run by tests/Test-Geometry.ps1 as
#   hyperdot.ps1 bench -Scene res://lod_field.tscn -Sweep lod=0,1,8 -Expect monitor:view/lod_threshold=sweep
# so the game gets --lod=0, --lod=1 or --lod=8: the viewport's mesh_lod_threshold, in pixels of error (1 is Godot's
# default, 0 draws every mesh at full detail). bench's primitives say what each draws.


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--lod="):
			get_viewport().mesh_lod_threshold = float(arg.substr(6))
	# What the viewport uses, not the flag's text: a run that ignored --lod fails.
	Performance.add_custom_monitor(&"view/lod_threshold", func() -> float: return get_viewport().mesh_lod_threshold)
	var sphere := SphereMesh.new()
	sphere.radial_segments = 128
	sphere.rings = 64
	# What the importer does for a .glb (meshes/generate_lods, on by default), done here at run time.
	var importer := ImporterMesh.new()
	importer.add_surface(Mesh.PRIMITIVE_TRIANGLES, sphere.get_mesh_arrays())
	importer.generate_lods(25.0, 60.0, [])
	var mesh := importer.get_mesh()
	for i in 64:
		var ball := MeshInstance3D.new()
		ball.mesh = mesh
		ball.position = Vector3((i % 8) * 4.0 - 14.0, 0.0, -6.0 - (i / 8) * 22.0)
		add_child(ball)
	var camera := Camera3D.new()
	camera.position = Vector3(0, 3, 0)
	camera.far = 500.0
	add_child(camera)
	camera.make_current()
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -30, 0)
	add_child(sun)
