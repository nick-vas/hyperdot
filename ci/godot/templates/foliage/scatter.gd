## Scattering by biome rules (#413): points no two closer than a spacing (Poisson-disc, Bridson's method), kept where
## the ground's slope, height and a noise mask allow, turned and sized from the seed, and grouped into one
## MultiMeshInstance3D per chunk so each chunk is culled on its own. The same seed gives the same plants on every machine
## and in the C# twin (Scatter.cs). .agents/skills/procgen/SKILL.md, .agents/skills/godot-shaders-vfx/foliage.md;
## tests/Test-Foliage.ps1 measures it.
##
##   var points := Scatter.poisson(seed, Rect2(-64, -64, 128, 128), 1.5)
##   var rules := {"max_slope_degrees": 30.0, "min_height": 0.5, "max_height": 40.0, "noise": meadow, "noise_min": 0.1}
##   var plants := Scatter.place(seed, points, terrain.height_at, rules)
##   for chunk in Scatter.to_multimeshes(plants, grass_mesh, 16.0):
##       add_child(chunk)
class_name Scatter
extends RefCounted


## Points in area no two closer than spacing (Bridson's Poisson-disc sampling): even cover without clumps or rows.
## tries is how many candidates each point gets before it stops growing (30, Bridson's value).
static func poisson(seed: int, area: Rect2, spacing: float, tries := 30) -> PackedVector2Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var cell := spacing / sqrt(2.0)
	var columns := maxi(1, ceili(area.size.x / cell))
	var rows := maxi(1, ceili(area.size.y / cell))
	var grid := PackedInt32Array()
	grid.resize(columns * rows)
	grid.fill(-1)
	var points := PackedVector2Array()
	var active := PackedInt32Array()
	var first := Vector2(area.position.x + rng.randf() * area.size.x, area.position.y + rng.randf() * area.size.y)
	points.append(first)
	active.append(0)
	grid[_cell_of(first, area, cell, columns, rows)] = 0
	while not active.is_empty():
		var pick := rng.randi_range(0, active.size() - 1)
		var from := points[active[pick]]
		var grown := false
		for attempt in tries:
			var angle := rng.randf() * TAU
			var distance := spacing * (1.0 + rng.randf())
			var candidate := from + Vector2(cos(angle), sin(angle)) * distance
			if not area.has_point(candidate):
				continue
			if _is_far(candidate, points, grid, area, cell, columns, rows, spacing):
				points.append(candidate)
				active.append(points.size() - 1)
				grid[_cell_of(candidate, area, cell, columns, rows)] = points.size() - 1
				grown = true
				break
		if not grown:
			active.remove_at(pick)
	return points


## The points the rules keep, as transforms standing on the ground: turned about y and sized from the seed. height is a
## Callable (x, z) -> metres. Rules (each optional): max_slope_degrees, min_height, max_height, noise (a FastNoiseLite)
## with noise_min (keep where the noise is at least this, -1 to 1), scale_min and scale_max (0.8 to 1.2), and
## align_to_slope (false: plants grow up, as grass and trees do; true: rocks and debris lie along the ground).
static func place(seed: int, points: PackedVector2Array, height: Callable, rules: Dictionary) -> Array[Transform3D]:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed + 1
	var max_slope: float = rules.get("max_slope_degrees", 90.0)
	var min_height: float = rules.get("min_height", -INF)
	var max_height: float = rules.get("max_height", INF)
	var noise: FastNoiseLite = rules.get("noise", null)
	var noise_min: float = rules.get("noise_min", -1.0)
	var scale_min: float = rules.get("scale_min", 0.8)
	var scale_max: float = rules.get("scale_max", 1.2)
	var align: bool = rules.get("align_to_slope", false)
	var out: Array[Transform3D] = []
	for p in points:
		# Draw the turn and size first, so a point's plant does not change when the rules drop another point.
		var yaw := rng.randf() * TAU
		var size := scale_min + rng.randf() * (scale_max - scale_min)
		var y: float = height.call(p.x, p.y)
		if y < min_height or y > max_height:
			continue
		var normal := ground_normal(height, p.x, p.y)
		if rad_to_deg(acos(clampf(normal.y, -1.0, 1.0))) > max_slope:
			continue
		if noise != null and noise.get_noise_2d(p.x, p.y) < noise_min:
			continue
		var basis := Basis(Vector3.UP, yaw).scaled(Vector3(size, size, size))
		if align:
			basis = Basis(Quaternion(Vector3.UP, normal)) * basis
		out.append(Transform3D(basis, Vector3(p.x, y, p.y)))
	return out


## The ground's normal at (x, z) from the height Callable, by central differences half a metre apart.
static func ground_normal(height: Callable, x: float, z: float) -> Vector3:
	var e := 0.5
	var dx: float = height.call(x - e, z) - height.call(x + e, z)
	var dz: float = height.call(x, z - e) - height.call(x, z + e)
	return Vector3(dx, 2.0 * e, dz).normalized()


## One MultiMeshInstance3D per chunk_size square of ground (a MultiMesh is culled as one box), positioned at the
## chunk's corner with its instances relative to it. Add them to the scene; set visibility_range_end on them for grass.
static func to_multimeshes(transforms: Array[Transform3D], mesh: Mesh, chunk_size: float) -> Array[MultiMeshInstance3D]:
	var chunks := {}
	for t in transforms:
		var key := Vector2i(floori(t.origin.x / chunk_size), floori(t.origin.z / chunk_size))
		if not chunks.has(key):
			chunks[key] = []
		chunks[key].append(t)
	var keys := chunks.keys()
	keys.sort()
	var out: Array[MultiMeshInstance3D] = []
	for key: Vector2i in keys:
		var corner := Vector3(key.x * chunk_size, 0.0, key.y * chunk_size)
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.mesh = mesh
		var list: Array = chunks[key]
		multimesh.instance_count = list.size()
		for i in list.size():
			var t: Transform3D = list[i]
			multimesh.set_instance_transform(i, Transform3D(t.basis, t.origin - corner))
		var node := MultiMeshInstance3D.new()
		node.multimesh = multimesh
		node.position = corner
		node.name = "Chunk_%d_%d" % [key.x, key.y]
		out.append(node)
	return out


static func _cell_of(p: Vector2, area: Rect2, cell: float, columns: int, rows: int) -> int:
	var cx := clampi(int((p.x - area.position.x) / cell), 0, columns - 1)
	var cy := clampi(int((p.y - area.position.y) / cell), 0, rows - 1)
	return cy * columns + cx


static func _is_far(p: Vector2, points: PackedVector2Array, grid: PackedInt32Array, area: Rect2, cell: float, columns: int, rows: int, spacing: float) -> bool:
	var cx := int((p.x - area.position.x) / cell)
	var cy := int((p.y - area.position.y) / cell)
	for y in range(maxi(cy - 2, 0), mini(cy + 3, rows)):
		for x in range(maxi(cx - 2, 0), mini(cx + 3, columns)):
			var index := grid[y * columns + x]
			if index >= 0 and points[index].distance_squared_to(p) < spacing * spacing:
				return false
	return true
