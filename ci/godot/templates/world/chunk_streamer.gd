## A world streamed in chunks (#418): a grid of chunk scenes around a target (the player, or its camera), loaded on a
## background thread as the target nears them and freed as it leaves, so a big world never sits in memory at once and
## crossing into a new chunk does not stall a frame. ChunkStreamer.cs is the C# twin.
## .agents/skills/world/SKILL.md.
##
## Each chunk is a scene at chunk_path (chunk_%d_%d.tscn, its x and z on the grid), its origin at the chunk's corner with
## the lowest x and z; a missing file is an empty chunk. Chunks within load_radius of the target's chunk load (nearest
## first, though a load can finish after a farther one's); a chunk is freed only past unload_radius, so walking back and forth across a border does not reload it. Loads
## run on a thread (ResourceLoader.load_threaded_request); what is left on the main thread, instancing and adding the
## scene, is spread over frames, max_adds_per_frame at a time.
##
## With origin_shift_distance above 0 the world keeps its origin near the target (a floating origin): when the target is
## farther than that from it, this node, the target and every node in the "floating_origin" group move back by a whole
## number of chunks, and origin_shifted tells the rest. Chunks are children of this node, so they move with it.
class_name ChunkStreamer
extends Node3D

signal chunk_loaded(coord: Vector2i, chunk: Node)
signal chunk_unloaded(coord: Vector2i)
signal origin_shifted(shift: Vector3)

## What the chunks stream around.
@export var target: Node3D
## The width of a chunk, in metres.
@export var chunk_size := 64.0
## The chunk scenes, with %d for the chunk's x and z on the grid.
@export var chunk_path := "res://world/chunks/chunk_%d_%d.tscn"
## Chunks to each side of the target's chunk that are loaded: 2 is a 5 x 5 square.
@export var load_radius := 2
## Chunks to each side past which a loaded chunk is freed; above load_radius (the hysteresis).
@export var unload_radius := 3
## Chunk scenes added to the tree per frame, the part of a load that stays on the main thread.
@export var max_adds_per_frame := 1
## Off: each chunk loads on the main thread when it is needed, a hitch at each border (tests, a world small enough).
@export var threaded := true
## Metres from the origin past which the world shifts back to it; 0 for never.
@export var origin_shift_distance := 0.0

## Where this node's origin is in the world: the sum of the shifts.
var origin_offset := Vector3.ZERO
var loaded: Dictionary[Vector2i, Node] = {}
var _pending: Dictionary[Vector2i, String] = {}
var _ready_scenes: Array = []
var _missing: Dictionary[Vector2i, bool] = {}
var _offsets: Array[Vector2i] = []


func _ready() -> void:
	if unload_radius <= load_radius:
		push_warning("ChunkStreamer: unload_radius must be above load_radius; using %d" % (load_radius + 1))
		unload_radius = load_radius + 1
	for z in range(-load_radius, load_radius + 1):
		for x in range(-load_radius, load_radius + 1):
			_offsets.append(Vector2i(x, z))
	_offsets.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.length_squared() < b.length_squared())


## The grid cell of a point in the world (not shifted by the floating origin).
func chunk_of(world: Vector3) -> Vector2i:
	return Vector2i(floori(world.x / chunk_size), floori(world.z / chunk_size))


## Loads requested and not yet collected, and loads collected and not yet added.
func waiting() -> int:
	return _pending.size() + _ready_scenes.size()


## Whether every chunk within load_radius of the target is in the tree, or has no file: not without a target, which streams
## nothing. placement_check.gd waits for it before it checks a level.
func setup_done() -> bool:
	if not is_instance_valid(target):
		return false
	var centre := chunk_of(target_world_position())
	return _offsets.all(func(offset: Vector2i) -> bool: return loaded.has(centre + offset) or _missing.has(centre + offset))


## The target's position in the world, the floating origin's shifts added back.
func target_world_position() -> Vector3:
	return target.global_position + origin_offset


func _process(_delta: float) -> void:
	if not is_instance_valid(target):
		return
	_forget_freed()
	_shift_origin()
	var centre := chunk_of(target_world_position())
	_request(centre)
	_collect(centre)
	_add(centre)
	_unload(centre)


func _request(centre: Vector2i) -> void:
	for offset in _offsets:
		var coord := centre + offset
		if loaded.has(coord) or _pending.has(coord) or _missing.has(coord) or _is_ready(coord):
			continue
		var path := chunk_path % [coord.x, coord.y]
		if not ResourceLoader.exists(path):
			_missing[coord] = true
			continue
		if threaded:
			if ResourceLoader.load_threaded_request(path) == OK:
				_pending[coord] = path
			else:
				_missing[coord] = true
		else:
			var scene := load(path) as PackedScene
			if scene == null:
				_missing[coord] = true
			else:
				_place(coord, scene)


func _collect(centre: Vector2i) -> void:
	for coord in _pending.keys():
		var path := _pending[coord]
		var status := ResourceLoader.load_threaded_get_status(path)
		if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			continue
		_pending.erase(coord)
		# Taken whatever the status, which also ends the loader's record of the request.
		var scene := ResourceLoader.load_threaded_get(path) as PackedScene
		if scene == null:
			push_warning("ChunkStreamer: %s did not load" % path)
			_missing[coord] = true
		elif _distance(coord, centre) <= unload_radius:
			_ready_scenes.append([coord, scene])


func _add(centre: Vector2i) -> void:
	_ready_scenes.sort_custom(func(a: Array, b: Array) -> bool: return _distance(a[0], centre) < _distance(b[0], centre))
	var added := 0
	while added < max_adds_per_frame and not _ready_scenes.is_empty():
		var entry: Array = _ready_scenes.pop_front()
		if _distance(entry[0], centre) > unload_radius:
			continue
		_place(entry[0], entry[1])
		added += 1


func _place(coord: Vector2i, scene: PackedScene) -> void:
	var chunk := scene.instantiate()
	if chunk is Node3D:
		(chunk as Node3D).position = Vector3(coord.x * chunk_size, 0.0, coord.y * chunk_size)
	add_child(chunk)
	loaded[coord] = chunk
	chunk_loaded.emit(coord, chunk)


func _unload(centre: Vector2i) -> void:
	for coord in loaded.keys():
		if _distance(coord, centre) > unload_radius:
			if is_instance_valid(loaded[coord]):
				loaded[coord].queue_free()
			loaded.erase(coord)
			chunk_unloaded.emit(coord)


# A chunk freed by other code (a destructible chunk, a level script) is forgotten, so it loads again while in range.
func _forget_freed() -> void:
	for coord in loaded.keys():
		if not is_instance_valid(loaded[coord]):
			loaded.erase(coord)
			chunk_unloaded.emit(coord)


func _shift_origin() -> void:
	if origin_shift_distance <= 0.0:
		return
	var at := target.global_position
	if Vector2(at.x, at.z).length() <= origin_shift_distance:
		return
	var shift := Vector3(snappedf(at.x, chunk_size), 0.0, snappedf(at.z, chunk_size))
	origin_offset += shift
	# Each node moves once: this node (and with it the chunks), the target and the floating_origin group, less any
	# under another of them (the camera under the player moves with the player).
	var movers: Array[Node3D] = [self]
	for node in [target] + get_tree().get_nodes_in_group(&"floating_origin"):
		if node is Node3D and not movers.has(node):
			movers.append(node)
	for node in movers:
		var nested := false
		for other in movers:
			if other != node and other.is_ancestor_of(node):
				nested = true
		if not nested:
			node.global_position -= shift
	origin_shifted.emit(shift)


func _is_ready(coord: Vector2i) -> bool:
	for entry in _ready_scenes:
		if entry[0] == coord:
			return true
	return false


static func _distance(a: Vector2i, b: Vector2i) -> int:
	return maxi(absi(a.x - b.x), absi(a.y - b.y))
