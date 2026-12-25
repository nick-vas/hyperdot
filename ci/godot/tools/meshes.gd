# Measures 3D scenes and models for the art runner (#339, docs/art-checks.md): run by `hyperdot.ps1 test` when art.json's
# classes set texelDensity, maxTriangles or height, or art.json names a reference:
#   godot --headless --path <project> -s <this file> -- --art-list=<abs file with one res:// path per line>
# Each path is loaded: a scene (an imported .glb, .gltf, .blend or .fbx is one too) is added to the tree so global
# transforms hold; a mesh (Godot imports .obj as one) is measured as it is. Over the visible MeshInstance3Ds,
# MultiMeshInstance3Ds (their mesh times their instances) and root CSG shapes: triangles (triangle lists and strips; lines
# and points are not triangles), distinct materials, the height of the transformed vertices, and per textured surface
# (an albedo texture of a BaseMaterial3D) its texel density, sqrt(UV area x texture pixels / world area), in pixels per
# metre. Prints "@@mesh <path>|<triangles>|<materials>|<height>|<density min>|<density max>" (height -1 with no mesh,
# density -1 without a textured surface), or "@@mesh error <path>|<why>". It always quits: a scene that frees or breaks
# itself is reported and the next one measured.
extends SceneTree

const StandIn = preload("stand_in.gd")


func _initialize() -> void:
	StandIn.add(self)
	var list_file := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--art-list="):
			list_file = arg.substr("--art-list=".length())
	var handle := FileAccess.open(list_file, FileAccess.READ)
	if handle == null:
		print("@@mesh error %s|cannot read the list" % list_file)
		print("@@mesh done")
		quit(1)
		return
	var paths := handle.get_as_text().split("\n", false)
	handle.close()
	# The tree runs from the first frame: before it, a node added to the root is not inside it and has no global transform.
	await process_frame
	for raw in paths:
		var path := raw.strip_edges()
		if path == "":
			continue
		var resource := load(path)
		if resource is Mesh:
			var holder := MeshInstance3D.new()
			holder.mesh = resource
			root.add_child(holder)
			await process_frame
			_report(path, holder)
			holder.free()
			continue
		var packed := resource as PackedScene
		if packed == null:
			print("@@mesh error %s|cannot load it as a scene or a mesh" % path)
			continue
		var scene := packed.instantiate()
		if scene == null:
			print("@@mesh error %s|the scene cannot be instantiated" % path)
			continue
		root.add_child(scene)
		await process_frame
		if not is_instance_valid(scene) or not scene.is_inside_tree():
			print("@@mesh error %s|the scene freed or removed itself in its first frame" % path)
			continue
		_report(path, scene)
		scene.free()
	print("@@mesh done")
	quit(0)


func _report(path: String, scene: Node) -> void:
	var result: Variant = _measure(scene)
	if result is String:
		print("@@mesh error %s|%s" % [path, result])
	else:
		print("@@mesh %s|%d|%d|%.4f|%.2f|%.2f" % [path, result[0], result[1], result[2], result[3], result[4]])


# [triangles, materials, height, density min, density max], or a String saying why it could not be measured.
func _measure(scene: Node) -> Variant:
	var triangles := 0
	var materials := {}
	var low := INF
	var high := -INF
	var density_min := INF
	var density_max := -INF
	var parts := []   # [Mesh, Transform3D, instance count, material override or null]
	var nodes: Array = scene.find_children("*", "", true, false)
	nodes.push_front(scene)
	for node in nodes:
		if node is Node3D and not (node as Node3D).is_visible_in_tree():
			continue
		if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
			parts.append([(node as MeshInstance3D).mesh, (node as Node3D).global_transform, 1, node])
		elif node is MultiMeshInstance3D and (node as MultiMeshInstance3D).multimesh != null and (node as MultiMeshInstance3D).multimesh.mesh != null:
			var multi := (node as MultiMeshInstance3D).multimesh
			parts.append([multi.mesh, (node as Node3D).global_transform, multi.instance_count, null])
		elif node is CSGShape3D and (node as CSGShape3D).is_root_shape():
			var baked: Array = (node as CSGShape3D).get_meshes()
			if baked.size() == 2 and baked[1] is Mesh:
				parts.append([baked[1], (node as Node3D).global_transform * (baked[0] as Transform3D), 1, null])
	for part in parts:
		var mesh: Mesh = part[0]
		var xform: Transform3D = part[1]
		var copies: int = part[2]
		for surface in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(surface)
			var raw_vertices: Variant = arrays[Mesh.ARRAY_VERTEX]
			if not raw_vertices is PackedVector3Array:
				continue
			var vertices: PackedVector3Array = raw_vertices
			for v in vertices:
				var y := (xform * v).y
				low = minf(low, y)
				high = maxf(high, y)
			# ArrayMesh says its primitive; a PrimitiveMesh (BoxMesh...) is always triangles.
			var primitive: int = mesh.call("surface_get_primitive_type", surface) if mesh.has_method("surface_get_primitive_type") else Mesh.PRIMITIVE_TRIANGLES
			if primitive != Mesh.PRIMITIVE_TRIANGLES and primitive != Mesh.PRIMITIVE_TRIANGLE_STRIP:
				continue
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] is PackedInt32Array else PackedInt32Array()
			var corners := indices.size() if indices.size() > 0 else vertices.size()
			@warning_ignore("integer_division")
			var count := corners / 3 if primitive == Mesh.PRIMITIVE_TRIANGLES else maxi(corners - 2, 0)
			triangles += count * copies
			var material: Material = null
			if part[3] != null:
				material = (part[3] as MeshInstance3D).get_active_material(surface)
			else:
				material = mesh.surface_get_material(surface)
			if material != null:
				materials[material.get_instance_id()] = true
			# Density: triangle lists with UVs and an albedo texture only (a ShaderMaterial's textures are its own business).
			var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array else PackedVector2Array()
			var texture: Texture2D = (material as BaseMaterial3D).albedo_texture if material is BaseMaterial3D else null
			if texture == null or uvs.size() != vertices.size() or primitive != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var world_area := 0.0
			var uv_area := 0.0
			for t in count:
				var a := indices[t * 3] if indices.size() > 0 else t * 3
				var b := indices[t * 3 + 1] if indices.size() > 0 else t * 3 + 1
				var c := indices[t * 3 + 2] if indices.size() > 0 else t * 3 + 2
				var pa := xform * vertices[a]
				var pb := xform * vertices[b]
				var pc := xform * vertices[c]
				world_area += (pb - pa).cross(pc - pa).length() / 2.0
				uv_area += absf((uvs[b] - uvs[a]).cross(uvs[c] - uvs[a])) / 2.0
			if world_area <= 0.0:
				continue
			var density := sqrt(uv_area * texture.get_width() * texture.get_height() / world_area)
			density_min = minf(density_min, density)
			density_max = maxf(density_max, density)
	var height := high - low if high >= low else -1.0
	if density_min == INF:
		density_min = -1.0
		density_max = -1.0
	return [triangles, materials.size(), height, density_min, density_max]
