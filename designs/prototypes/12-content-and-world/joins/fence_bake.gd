## Bakes a mesh repeated along a path to an ordinary mesh file, so the game ships without PathMesh3D's library and the
## fence also works on phones and the web. Run it in the editor or in CI, on a desktop:
##   godot --headless --path . --script res://joins/fence_bake.gd -- res://levels/fence_source.tscn res://levels/fence.res
extends SceneTree

const LAST_FRAME := 60  # A script error must not leave Godot running.

var _frame := 0


func _process(_delta: float) -> bool:
	_frame += 1
	var args := OS.get_cmdline_user_args()
	if _frame == 1:
		if args.size() != 2 or not ClassDB.class_exists(&"PathMesh3D"):
			return _stop("needs a source scene, an output .res, and the PathMesh3D add-on")
		root.add_child((load(args[0]) as PackedScene).instantiate())
	elif _frame == 4:  # The add-on builds its mesh at the end of a frame.
		var found := root.find_children("*", "PathMesh3D", true, false)
		if found.size() != 1:
			return _stop("%s has %d PathMesh3D nodes, wanted 1" % [args[0], found.size()])
		var mesh: Mesh = found[0].call(&"get_baked_mesh")
		if mesh == null or mesh.get_surface_count() == 0:
			return _stop("%s gave an empty mesh" % args[0])
		if ResourceSaver.save(mesh, args[1]) != OK:
			return _stop("could not write %s" % args[1])
		print("fence_bake: %d triangles to %s" % [mesh.get_faces().size() / 3, args[1]])
		quit(0)
	elif _frame > LAST_FRAME:
		return _stop("stopped after an error")
	return false


func _stop(why: String) -> bool:
	printerr("fence_bake: ", why)
	quit(1)
	return false
