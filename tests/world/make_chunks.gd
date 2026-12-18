extends SceneTree
# Heavy chunk scenes for the flight bench of tests/Test-World.ps1 (#418): res://heavy/chunk_<x>_<z>.tscn for x -1 to 11 and
# z -1 to 1, each a 32 m ground of VERTICES vertices in a text scene, so reading one takes long enough to see:
#   godot --headless --path <dir> -s res://make_chunks.gd
# Prints "CHUNKS <count> <bytes of one>".

const VERTICES := 60000


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute("res://heavy")
	var rng := RandomNumberGenerator.new()
	rng.seed = 418
	var count := 0
	for z in range(-1, 2):
		for x in range(-1, 12):
			var points := PackedVector3Array()
			points.resize(VERTICES)
			for i in VERTICES:
				points[i] = Vector3(rng.randf() * 32.0, rng.randf() * 0.2, rng.randf() * 32.0)
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = points
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			var chunk := Node3D.new()
			chunk.name = "Chunk"
			var ground := MeshInstance3D.new()
			ground.name = "Ground"
			ground.mesh = mesh
			chunk.add_child(ground)
			ground.owner = chunk
			var packed := PackedScene.new()
			packed.pack(chunk)
			ResourceSaver.save(packed, "res://heavy/chunk_%d_%d.tscn" % [x, z])
			chunk.free()
			count += 1
	print("CHUNKS %d %d" % [count, FileAccess.get_file_as_bytes("res://heavy/chunk_0_0.tscn").size()])
	quit()
