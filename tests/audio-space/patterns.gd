extends SceneTree
# The footstep and soundscape templates (#417, ci/godot/templates/audio), headless at a fixed 60 frames a second (physics
# steps as in a game, faster than real time). Run by tests/Test-AudioSpace.ps1:
#   godot --headless --fixed-fps 60 --path <dir> -s res://patterns.gd
#   footsteps   a walker at 2 m/s over five floors, each naming its surface another way (metadata, a GridMap item, a group,
#               a physics material, nothing), then a 2 m gap: each step, the x it was taken at, its surface and stream
#   soundscape  two soundscapes with one seed over 120 s: each one-shot's time, distance and height from the listener
# Prints one line, "PATTERNS <json>".

const SURFACES: Array[StringName] = [&"grass", &"wood", &"stone", &"metal", &"default"]

var report := {}


func _initialize() -> void:
	_run.call_deferred()


func _tone() -> AudioStreamWAV:
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = 22050
	var data := PackedByteArray()
	data.resize(2205 * 2)
	stream.data = data
	return stream


func _run() -> void:
	report["footsteps"] = await _footsteps()
	report["soundscape"] = await _soundscape()
	print("PATTERNS " + JSON.stringify(report))
	quit()


func _floor(from_x: float, to_x: float) -> StaticBody3D:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(to_x - from_x, 1.0, 4.0)
	shape.shape = box
	body.add_child(shape)
	body.position = Vector3((from_x + to_x) / 2.0, -0.5, 0.0)
	root.add_child(body)
	return body


# Floors along x: grass (metadata) 0-4, wood (GridMap item) 4-8, stone (group) 8-12, metal (physics material) 12-16, plain
# 16-20, nothing 20-22, grass again 22-26.
func _footsteps() -> Dictionary:
	_floor(0.0, 4.0).set_meta(&"surface", "grass")
	var library := MeshLibrary.new()
	library.create_item(0)
	library.set_item_name(0, "wood")
	var cell := BoxShape3D.new()
	cell.size = Vector3(2.0, 2.0, 2.0)
	library.set_item_shapes(0, [cell, Transform3D.IDENTITY])
	var grid := GridMap.new()
	grid.mesh_library = library
	grid.cell_size = Vector3(2.0, 2.0, 2.0)
	root.add_child(grid)
	for x in [2, 3]:
		for z in [-1, 0]:
			grid.set_cell_item(Vector3i(x, -1, z), 0)
	_floor(8.0, 12.0).add_to_group(&"stone")
	var metal := PhysicsMaterial.new()
	metal.resource_name = "metal"
	_floor(12.0, 16.0).physics_material_override = metal
	_floor(16.0, 20.0)
	_floor(22.0, 26.0).set_meta(&"surface", "grass")

	var walker := Node3D.new()
	walker.position = Vector3(0.0, 0.0, 0.2)
	root.add_child(walker)
	var player := AudioStreamPlayer3D.new()
	walker.add_child(player)
	var feet: Footsteps = load("res://footsteps.gd").new()
	feet.player = player
	var streams := {}
	for surface in SURFACES:
		streams[surface] = _tone()
		feet.sounds[surface] = streams[surface]
	walker.add_child(feet)
	var steps := []
	feet.stepped.connect(func(surface: StringName) -> void:
		var stream_name := ""
		for key in streams:
			if streams[key] == player.stream:
				stream_name = key
		steps.append({"x": snappedf(walker.position.x, 0.01), "surface": surface, "stream": stream_name, "playing": player.playing}))
	for i in 10:
		await physics_frame
	while walker.position.x < 25.5:
		walker.position.x += 2.0 / 60.0
		await physics_frame
	var walked := steps.size()
	# stride 0 turns the stride steps off (an animated character calls step()); setting it back turns them on again.
	feet.stride = 0.0
	walker.position.x = 22.2
	for i in 30:
		walker.position.x += 2.0 / 60.0
		await physics_frame
	var stride_off := steps.size() - walked
	feet.stride = 0.7
	while walker.position.x < 25.5:
		walker.position.x += 2.0 / 60.0
		await physics_frame
	var stride_back := steps.size() - walked - stride_off
	steps.resize(walked)
	# Which way of naming wins when a collider has several: metadata, then a GridMap item, then a group, then a material.
	var all_ways := StaticBody3D.new()
	all_ways.set_meta(&"surface", "grass")
	all_ways.add_to_group(&"stone")
	all_ways.physics_material_override = metal
	var group_and_material := StaticBody3D.new()
	group_and_material.add_to_group(&"stone")
	group_and_material.physics_material_override = metal
	grid.set_meta(&"surface", "grass")
	var grid_meta := Footsteps.surface_of(grid, Vector3(5.0, 0.0, 0.0), SURFACES)
	grid.remove_meta(&"surface")
	grid.add_to_group(&"stone")
	var order := [Footsteps.surface_of(all_ways, Vector3.ZERO, SURFACES), grid_meta,
		Footsteps.surface_of(grid, Vector3(5.0, 0.0, 0.0), SURFACES), Footsteps.surface_of(group_and_material, Vector3.ZERO, SURFACES)]
	all_ways.free()
	group_and_material.free()
	return {"stride": feet.stride, "steps": steps, "stride_off": stride_off, "stride_back": stride_back, "order": order,
		"surface_of_null": Footsteps.surface_of(null, Vector3.ZERO, SURFACES)}


# Two soundscapes with seed 7, each with a bed and three one-shots, listener at the origin, over 120 s.
func _soundscape() -> Dictionary:
	var camera := Camera3D.new()
	camera.position = Vector3(3.0, 1.5, -2.0)
	root.add_child(camera)
	camera.make_current()
	var runs := []
	var beds_playing := []
	var bed_starts := []
	var scapes := []
	for copy in 2:
		var scape: Soundscape = load("res://soundscape.gd").new()
		scape.random_seed = 7
		var bed := _tone()
		bed.loop_mode = AudioStreamWAV.LOOP_FORWARD
		bed.loop_end = 2205
		# A null entry (an empty slot in the inspector) is skipped.
		scape.beds = [bed, null]
		scape.one_shots = [_tone(), _tone(), _tone()]
		var shots := []
		runs.append(shots)
		scape.played.connect(func(stream: AudioStream, at: Vector3) -> void:
			var offset := at - camera.global_position
			shots.append({"frame": Engine.get_process_frames(),
				"distance": snappedf(Vector2(offset.x, offset.z).length(), 0.001), "height": snappedf(offset.y, 0.001),
				"index": scape.one_shots.find(stream)}))
		root.add_child(scape)
		scapes.append(scape)
		bed_starts.append(snappedf(scape.bed_players[0].get_playback_position(), 0.0001))
	# The bed starts where the seed's first draw puts it in its 0.1 s stream.
	var expect := RandomNumberGenerator.new()
	expect.seed = 7
	var bed_expected := snappedf(expect.randf() * 0.1, 0.0001)
	var start := Engine.get_process_frames()
	while Engine.get_process_frames() - start < 120 * 60:
		await process_frame
	for scape in scapes:
		beds_playing.append(scape.bed_players.size() == 1 and scape.bed_players[0].playing)
	var first: Array = runs[0]
	var gaps := []
	for i in range(1, first.size()):
		gaps.append(snappedf((first[i].frame - first[i - 1].frame) / 60.0, 0.001))
	var same: bool = first.size() == runs[1].size()
	for i in mini(first.size(), runs[1].size()):
		same = same and first[i].distance == runs[1][i].distance and first[i].height == runs[1][i].height and first[i].index == runs[1][i].index
	# A hitch: one 30 s frame (a level load) with the default 4 to 12 s interval, then a second of frames.
	var hitched: Soundscape = load("res://soundscape.gd").new()
	hitched.random_seed = 3
	hitched.one_shots = [_tone()]
	var hitch_shots := []
	hitched.played.connect(func(_stream: AudioStream, _at: Vector3) -> void: hitch_shots.append(1))
	root.add_child(hitched)
	hitched.set_process(false)
	hitched._process(30.0)
	var in_hitch := hitch_shots.size()
	for i in 60:
		hitched._process(1.0 / 60.0)
	var after_hitch := hitch_shots.size() - in_hitch
	hitched.free()
	return {"count": first.size(), "gaps": gaps, "shots": first, "same_with_seed": same, "beds_playing": beds_playing,
		"bed_starts": bed_starts, "bed_expected": bed_expected, "in_hitch": in_hitch, "after_hitch": after_hitch,
		"interval": [scapes[0].interval_min, scapes[0].interval_max], "distance": [scapes[0].distance_min, scapes[0].distance_max],
		"height": [scapes[0].height_min, scapes[0].height_max]}
