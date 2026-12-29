extends "res://smoke_base.gd"


func run() -> void:
	check(ClassDB.can_instantiate(&"PathMesh3D"), "PathMesh3D is registered")
	var said := []
	var code := OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script", "res://joins/fence_bake.gd", "--", "res://fence_source.tscn", "res://fence.res"], said, true)
	var mesh := load("res://fence.res") as Mesh if code == 0 else null
	check(mesh != null and mesh.get_class() == "ArrayMesh" and mesh.get_faces().size() > 36, "fence_bake.gd saves the fence as an ordinary mesh%s" % ("" if mesh != null else ": " + str(said).right(300)))
	code = OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script", "res://joins/fence_bake.gd", "--", "res://no_fence.tscn", "res://none.res"], said, true)
	check(code == 1, "and stops with exit code 1 for a scene without one (%d)" % code)
