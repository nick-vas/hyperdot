## A road, rail bed or river as a ribbon mesh along a Curve3D (#418): two edges width apart, following the curve's turns
## and tilt, with UV v counting metres along it (a texture repeats every uv_metres) and u across it. RoadRibbon.cs is the
## C# twin. .agents/skills/world/SKILL.md.
##
## For a junction, end each road short of it (start_trim and end_trim, the junction's radius) and place a junction piece
## (a scene modelled once) where the curves meet, so the roads do not cross over each other. Build at load or in a tool
## script, not per frame; give it a collider with create_trimesh_shape() on the result.
class_name RoadRibbon
extends RefCounted


## The ribbon along curve, from start_trim metres after its start to end_trim before its end, a cross-section every step
## metres (and at both ends). Empty when the trimmed curve is shorter than a step.
static func build(curve: Curve3D, width: float, step := 1.0, uv_metres := 4.0, start_trim := 0.0, end_trim := 0.0) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var length := curve.get_baked_length()
	var from := start_trim
	var to := length - end_trim
	if curve.point_count < 2 or step <= 0.0 or to - from < step:
		return mesh
	var offsets := PackedFloat32Array()
	var i := 0
	while from + i * step < to:
		offsets.append(from + i * step)
		i += 1
	offsets.append(to)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	for offset in offsets:
		var frame := curve.sample_baked_with_rotation(offset, true, true)
		var side := frame.basis.x.normalized() * width * 0.5
		var up := frame.basis.y.normalized()
		vertices.append_array([frame.origin - side, frame.origin + side])
		normals.append_array([up, up])
		var v := (offset - from) / uv_metres
		uvs.append_array([Vector2(0.0, v), Vector2(1.0, v)])
	var indices := PackedInt32Array()
	for section in offsets.size() - 1:
		var a := section * 2
		# Clockwise seen from above, Godot's front faces: the top is the side drawn.
		indices.append_array([a, a + 2, a + 1, a + 1, a + 2, a + 3])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
