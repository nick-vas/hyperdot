# Measures frame pacing of one scene and prints the result as one "@@bench <json>" line. Run by `hyperdot.ps1 bench`:
#   godot [--headless] --path <project> -s <this file> -- --bench-scene=res://x.tscn --bench-seconds=20 --bench-warmup=3 [game args]
# It records the wall-clock time of every frame, not an average FPS: averages hide the hitches players notice. Game args
# after "--" stay visible to the game (OS.get_cmdline_user_args()), so a "--stress" or "--autoplay" flag still works.
# Custom monitors the game registers (Performance.add_custom_monitor), for example C# GC collection counts, are reported as
# start, end and delta. Two have names the kit knows: "hyperdot/allocated_bytes" (C#: GC.GetTotalAllocatedBytes(true),
# every thread) and "hyperdot/allocated_bytes_main" (GC.GetAllocatedBytesForCurrentThread(), read here on the main
# thread). When the first is registered, both are read after every measured frame and "allocations" says how many bytes
# each frame allocated: a collection count lags by megabytes and varies by machine, a per-frame count does not. The read
# pauses the runtime for about a microsecond (more with many threads); unpaced, its time is left out like the counting's.
# Each frame time is paired with where the camera was, so slow frames get a place as well as a time: "hotspots" are the
# grid cells of camera positions with the worst 99th-percentile frame time (--bench-cell sets the cell size).
# "loadMs" is how long the scene took from load() until its first frame was done: reading the resource, instantiating
# it, adding it to the tree (its _ready) and drawing that frame. "frameHistogram" puts every frame in a fixed bucket by the
# frame rate it would sustain: 120, 60, 30 and 20 fps (8.33, 16.67, 33.33 and 50 ms), and slower.
# "subjects" (--bench-subject=<n>:<name>, one per -Expect; "=<n>" for exactly n) proves the run measured what it was meant
# to: a benchmark that says a hair system costs nothing has measured nothing if only 2 of 16 characters wore it. A subject
# is a node group, counted as the members drawn, or "monitor:<name>", a Performance monitor the game registers (its own
# count, which knows its own LOD). Counting samples about 10 times a second; unless V-Sync or a frame cap paces the run,
# the time it takes is left out of the next frame's time (--bench-size=WxH is -Resolution, for a headless run).
# "warmup" and "pipelines" (#419) keep apart what the steady frame time leaves out: the warm-up's own frames and hitches, and
# the render pipelines Godot compiled while loading, warming up and measuring (its PIPELINE_COMPILATIONS_* monitors). A
# pipeline compiled during the measured run is first use (a hitch unless Godot's ubershader hid it: measuredHitches counts
# the frames that were both), and each hitch says how many compiled in its frame.
# "scenes" says which scenes the measured frames were in (#472): a boot autoload that sends a level to the title screen would
# otherwise have the title's numbers filed under the level's name. "resolution" is a size the window had while measured: the
# one asked for (--bench-size) only when it had it in every frame ("sizeMatches").
extends SceneTree

# Godot's pipeline compilation monitors (4.4 and later), by the name "pipelines" reports them under.
const PIPELINE_MONITORS := {"canvas": Performance.PIPELINE_COMPILATIONS_CANVAS, "mesh": Performance.PIPELINE_COMPILATIONS_MESH,
	"surface": Performance.PIPELINE_COMPILATIONS_SURFACE, "draw": Performance.PIPELINE_COMPILATIONS_DRAW,
	"specialization": Performance.PIPELINE_COMPILATIONS_SPECIALIZATION}
# The warm-up's slowest frames listed in "warmup".
const MAX_WARMUP_FRAMES := 5

const MAX_HITCHES := 50
const MAX_HOTSPOTS := 10
# Default hotspot cell: 10 m in 3D (a room, a stretch of road), 512 px in 2D (about a quarter of a 1080p screen's width).
const CELL_3D := 10.0
const CELL_2D := 512.0
# Upper bounds of the frame-time histogram's buckets, in ms: a frame at most this long sustains 120, 60, 30 and 20 fps.
const HISTOGRAM_MS := [1000.0 / 120.0, 1000.0 / 60.0, 1000.0 / 30.0, 1000.0 / 20.0]
# How often subjects are counted: often enough to see a crowd come and go, rarely enough to cost nothing measurable.
const SUBJECT_INTERVAL_USEC := 100000
const ALLOCATED := &"hyperdot/allocated_bytes"
const ALLOCATED_MAIN := &"hyperdot/allocated_bytes_main"
# The frames that allocated most, listed in "allocations".
const MAX_ALLOCATING_FRAMES := 10

var _options := {}
# Which scene the game is in (stage.gd), and the measured frames and milliseconds of each scene by name ("" for none).
var _stage: RefCounted
var _scenes := {}
# One entry per --bench-subject: name, expected (the count a sample must reach, or equal when exact), monitor (true for
# "monitor:<name>"), and
# the running tallies.
var _subjects := []
# Headless with a Camera2D: a SubViewport of the player's window's size, the copy of the camera in it, and the camera
# it copies (see _sync_window_camera).
var _window_viewport: SubViewport
var _window_camera: Camera2D
var _window_followed: Camera2D
# The Camera2D settings that place its view, copied to that copy when the camera has them. Rotation smoothing is not
# copied: the copy takes the camera's smoothed angle instead (see _sync_window_camera).
const CAMERA_2D_SETTINGS := ["anchor_mode", "ignore_rotation", "offset", "zoom", "process_callback", "limit_enabled",
	"limit_left", "limit_top", "limit_right", "limit_bottom", "limit_smoothed", "position_smoothing_enabled",
	"position_smoothing_speed", "drag_horizontal_enabled",
	"drag_vertical_enabled", "drag_horizontal_offset", "drag_vertical_offset", "drag_left_margin", "drag_top_margin",
	"drag_right_margin", "drag_bottom_margin"]


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--bench-subject="):
			_add_subject(arg.trim_prefix("--bench-subject="))
		elif arg.begins_with("--bench-") and arg.contains("="):
			_options[arg.get_slice("=", 0).trim_prefix("--bench-")] = arg.get_slice("=", 1)
	var scene_path := str(_options.get("scene", ""))
	if scene_path == "":
		scene_path = str(ProjectSettings.get_setting("application/run/main_scene", ""))
	var seconds := float(_options.get("seconds", "10"))
	var warmup := float(_options.get("warmup", "3"))
	if scene_path == "":
		_finish({"error": "no scene: pass -Scene or set a main scene"})
		return
	var pipelines_start := _pipelines()
	var load_start := Time.get_ticks_usec()
	var packed := load(scene_path) as PackedScene
	if packed == null:
		_finish({"error": "cannot load %s" % scene_path})
		return
	var loaded := Time.get_ticks_usec()
	var scene := packed.instantiate()
	var instantiated := Time.get_ticks_usec()
	root.add_child(scene)
	current_scene = scene
	_stage = load((get_script() as Script).resource_path.get_base_dir().path_join("stage.gd")).new()
	_stage.start(self, scene, scene.scene_file_path if scene.scene_file_path != "" else scene_path)
	_note_scene()
	# The scene's _ready runs on the next frame, not inside _initialize; custom monitors it registers exist only after that.
	await process_frame
	var first_frame := Time.get_ticks_usec()
	var pipelines_loaded := _pipelines()
	if not _headless() and _stage.use_window(root, _options_size()):
		await process_frame

	# Warm-up: first frames compile pipelines and fill caches, and would otherwise dominate the worst-case numbers. Their
	# times are kept apart, in "warmup".
	var warm_start := Time.get_ticks_usec()
	var warm_last := warm_start
	var warm_times := PackedFloat64Array()
	var warm_stamps := PackedFloat64Array()
	while Time.get_ticks_usec() - warm_start < warmup * 1000000.0:
		await process_frame
		var warm_now := Time.get_ticks_usec()
		warm_times.append((warm_now - warm_last) / 1000.0)
		warm_stamps.append((warm_now - warm_start) / 1000000.0)
		warm_last = warm_now
		_note_scene()
		# The copy of a Camera2D follows from the start, so its smoothing and drag have caught up when measuring begins.
		if not _subjects.is_empty():
			_sync_window_camera()

	var monitors := {}
	for monitor_name in Performance.get_custom_monitor_names():
		monitors[str(monitor_name)] = {"start": Performance.get_custom_monitor(monitor_name)}
	# Bytes allocated by each measured frame, from the monitors read after the frame before (or at the start).
	var allocated_read := Performance.has_custom_monitor(ALLOCATED)
	var allocated_main_read := allocated_read and Performance.has_custom_monitor(ALLOCATED_MAIN)
	var allocated := PackedInt64Array()
	var allocated_main := PackedInt64Array()
	var allocated_last := int(Performance.get_custom_monitor(ALLOCATED)) if allocated_read else 0
	var allocated_main_last := int(Performance.get_custom_monitor(ALLOCATED_MAIN)) if allocated_main_read else 0
	var pipelines_warm := _pipelines()
	var pipelines_last := _pipeline_total(pipelines_warm)
	var compiled := PackedInt32Array()
	var objects_start := Performance.get_monitor(Performance.OBJECT_COUNT)
	var memory_start := Performance.get_monitor(Performance.MEMORY_STATIC)

	var times := PackedFloat64Array()
	var stamps := PackedFloat64Array()
	var draw_calls := PackedFloat64Array()
	var primitives := PackedFloat64Array()
	var gpu_ms := PackedFloat64Array()
	# Where each frame was seen from, and by which kind of camera (3, 2, or 0 for none).
	var places := PackedVector3Array()
	var kinds := PackedByteArray()
	# GPU time per frame: what shaders, particles and post-processing cost (0 when nothing is drawn).
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	# Per system (#419), in ms: the root viewport's CPU render time each frame (GPU time is gpu_ms), and physics and
	# navigation as Godot's monitors give them: refreshed once a second with the slowest tick of that second, so they are
	# read once a second. TIME_PROCESS is left out: it includes drawing, so it is not the scripts' share. The markers bound
	# the measured run in the log, for the GPU profile (-GpuProfile).
	var render_cpu := PackedFloat64Array()
	var per_second := {"physics": PackedFloat64Array(), "navigation": PackedFloat64Array()}
	var next_second := 1.0
	# Headless there is no window to resize: --bench-size is the size counted against.
	var asked_size := _options_size()
	var check_size := asked_size != Vector2i.ZERO and not _headless()
	var other_size := Vector2i.ZERO
	var other_size_frames := 0
	print("@@bench-measuring")
	var start := Time.get_ticks_usec()
	var last := start
	var last_count := start - SUBJECT_INTERVAL_USEC
	var count_ms := PackedFloat64Array()
	var vsync := DisplayServer.window_get_vsync_mode()
	var paced := Engine.max_fps > 0 or (not _headless() and (vsync == DisplayServer.VSYNC_ENABLED or vsync == DisplayServer.VSYNC_ADAPTIVE))
	while last - start < seconds * 1000000.0:
		await process_frame
		var now := Time.get_ticks_usec()
		# First, so nothing the benchmark does below falls between this frame and its count. process_frame resumes before
		# this frame's _process calls, so a delta holds the previous frame's _process and drawing: like the frame time, a
		# frame's bytes are pinned one frame late, which totals and the limit do not mind.
		var read_spent := 0
		if allocated_read:
			var value := int(Performance.get_custom_monitor(ALLOCATED))
			allocated.append(value - allocated_last)
			allocated_last = value
			if allocated_main_read:
				var main_value := int(Performance.get_custom_monitor(ALLOCATED_MAIN))
				allocated_main.append(main_value - allocated_main_last)
				allocated_main_last = main_value
			read_spent = Time.get_ticks_usec() - now
		times.append((now - last) / 1000.0)
		_note_scene(times[-1])
		if check_size and root.size != asked_size:
			other_size = root.size
			other_size_frames += 1
		stamps.append((now - start) / 1000000.0)
		draw_calls.append(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
		primitives.append(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
		gpu_ms.append(RenderingServer.viewport_get_measured_render_time_gpu(root.get_viewport_rid()))
		render_cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(root.get_viewport_rid()))
		if stamps[-1] >= next_second:
			# After a frame over a second long, the next reading is a second after this one, not a second after the last.
			next_second = floorf(stamps[-1]) + 1.0
			per_second["physics"].append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
			per_second["navigation"].append(Performance.get_monitor(Performance.TIME_NAVIGATION_PROCESS) * 1000.0)
		var pipelines_now := _pipeline_total(_pipelines())
		compiled.append(pipelines_now - pipelines_last)
		pipelines_last = pipelines_now
		_sample_camera(places, kinds)
		if not _subjects.is_empty():
			_sync_window_camera()
		# Unpaced, the next frame's time starts after the reads (see the counting below).
		last = now + (0 if paced else read_spent)
		if not _subjects.is_empty() and now - last_count >= SUBJECT_INTERVAL_USEC:
			var count_start := Time.get_ticks_usec()
			_count_subjects()
			var spent := Time.get_ticks_usec() - count_start
			count_ms.append(spent / 1000.0)
			last_count = now
			# Unpaced, the next frame's time starts after the counting: it is the benchmark's work, not the game's. Paced by
			# V-Sync or a frame cap, the wait for the next frame absorbs it, and leaving it out would make frames look
			# shorter than the pacing allows.
			if not paced:
				last += spent

	print("@@bench-measured")
	for monitor_name in monitors:
		var end_value: Variant = Performance.get_custom_monitor(StringName(monitor_name))
		monitors[monitor_name]["end"] = end_value
		monitors[monitor_name]["delta"] = float(end_value) - float(monitors[monitor_name]["start"])

	var sorted := times.duplicate()
	sorted.sort()
	var count := sorted.size()
	var total := 0.0
	for t in sorted:
		total += t
	var p50 := _percentile(sorted, 0.50)
	var hitch_ms := maxf(2.0 * p50, 8.33)
	var hitches := []
	var hitch_count := 0
	for i in times.size():
		if times[i] > hitch_ms:
			hitch_count += 1
			if hitches.size() < MAX_HITCHES:
				hitches.append({"t": snappedf(stamps[i], 0.001), "ms": snappedf(times[i], 0.01), "pos": _place(places[i], kinds[i]), "pipelines": compiled[i]})
	var pipelines_end := _pipelines()
	var first_use_frames := 0
	var first_use_hitches := 0
	for i in compiled.size():
		if compiled[i] > 0:
			first_use_frames += 1
			if times[i] > hitch_ms:
				first_use_hitches += 1
	var warm_sorted := warm_times.duplicate()
	warm_sorted.sort()
	var warm_slowest := []
	for i in warm_times.size():
		warm_slowest.append({"t": snappedf(warm_stamps[i], 0.001), "ms": snappedf(warm_times[i], 0.01)})
	warm_slowest.sort_custom(func(a, b): return a["ms"] > b["ms"])
	var warm_hitches := 0
	for t in warm_times:
		if t > hitch_ms:
			warm_hitches += 1
	var kind := _main_kind(kinds)
	var cell := float(_options.get("cell", "0"))
	if cell <= 0.0:
		cell = CELL_3D if kind == 3 else CELL_2D
	if kind == 0:
		cell = 0.0
	var draw_total := 0.0
	var draw_max := 0.0
	for d in draw_calls:
		draw_total += d
		draw_max = maxf(draw_max, d)

	var scenes := []
	for scene_name in _scenes:
		scenes.append({"scene": scene_name if scene_name != "" else null, "frames": _scenes[scene_name].frames, "seconds": snappedf(_scenes[scene_name].ms / 1000.0, 0.01)})
	var size := other_size if other_size != Vector2i.ZERO else root.size

	@warning_ignore("incompatible_ternary")
	_finish({
		"scene": scene_path,
		"askedScene": _stage.asked,
		"scenes": scenes,
		"sceneAtEnd": _stage.name if _stage.name != "" else null,
		"sceneReplacedAt": snappedf(maxi(0, _stage.replaced_at - first_frame) / 1000000.0, 0.01) if _stage.replaced_at >= 0 else null,
		"seconds": seconds,
		"warmupSeconds": warmup,
		"frames": count,
		"fps": {
			"avg": snappedf(1000.0 * count / total, 0.1) if total > 0 else 0.0,
			"low1": snappedf(1000.0 / _slowest_mean(sorted, 0.01), 0.1),
			"low01": snappedf(1000.0 / _slowest_mean(sorted, 0.001), 0.1),
		},
		"frameMs": {
			"avg": snappedf(total / maxi(count, 1), 0.001),
			"p50": snappedf(p50, 0.001),
			"p90": snappedf(_percentile(sorted, 0.90), 0.001),
			"p99": snappedf(_percentile(sorted, 0.99), 0.001),
			"max": snappedf(sorted[count - 1], 0.001) if count > 0 else 0.0,
		},
		"frameHistogram": _histogram(sorted),
		"over20ms": _count_over(sorted, 20.0),
		"over33ms": _count_over(sorted, 33.0),
		"hitchThresholdMs": snappedf(hitch_ms, 0.01),
		"hitches": hitches,
		"hitchCount": hitch_count,
		"camera": {3: "3d", 2: "2d"}.get(kind, "none"),
		"hotspotCell": cell,
		"hotspots": _hotspots(times, places, kinds, kind, cell),
		"loadMs": snappedf((first_frame - load_start) / 1000.0, 0.1),
		"loadBreakdownMs": {
			"resource": snappedf((loaded - load_start) / 1000.0, 0.1),
			"instantiate": snappedf((instantiated - loaded) / 1000.0, 0.1),
			"firstFrame": snappedf((first_frame - instantiated) / 1000.0, 0.1),
		},
		"warmup": {
			"frames": warm_times.size(),
			"maxMs": snappedf(warm_sorted[-1], 0.001) if warm_sorted.size() > 0 else 0.0,
			"p50Ms": snappedf(_percentile(warm_sorted, 0.50), 0.001) if warm_sorted.size() > 0 else 0.0,
			"hitchCount": warm_hitches,
			"slowest": warm_slowest.slice(0, MAX_WARMUP_FRAMES),
		},
		"pipelines": {
			"load": _pipeline_delta(pipelines_start, pipelines_loaded),
			"warmup": _pipeline_delta(pipelines_loaded, pipelines_warm),
			"measured": _pipeline_delta(pipelines_warm, pipelines_end),
			"measuredFrames": first_use_frames,
			"measuredHitches": first_use_hitches,
		},
		"drawCalls": {"avg": snappedf(draw_total / maxi(count, 1), 0.1), "max": draw_max},
		"primitives": _avg_max(primitives, 1.0),
		"gpuMs": _avg_max(gpu_ms, 0.001),
		"systemsMs": {"renderCpu": _spread(render_cpu), "renderGpu": _spread(gpu_ms),
			"physicsTick": _spread(per_second["physics"]), "navigationTick": _spread(per_second["navigation"])},
		"textureMemoryMB": snappedf(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0, 0.01),
		"videoMemoryMB": snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.01),
		"objects": {"start": objects_start, "end": Performance.get_monitor(Performance.OBJECT_COUNT)},
		"staticMemoryMB": {
			"start": snappedf(memory_start / 1048576.0, 0.01),
			"end": snappedf(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0, 0.01),
		},
		"customMonitors": monitors,
		"allocations": _allocations(allocated, allocated_main, stamps) if allocated_read else null,
		"subjects": _subject_results(),
		"subjectSampling": {"samples": count_ms.size(), "intervalMs": SUBJECT_INTERVAL_USEC / 1000.0, "costMs": _avg_max(count_ms, 0.001), "costExcluded": not paced},
		"display": DisplayServer.get_name(),
		"renderer": RenderingServer.get_current_rendering_method(),
		"driver": RenderingServer.get_current_rendering_driver_name(),
		"vsync": DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED if DisplayServer.get_name() != "headless" else false,
		"maxFps": Engine.max_fps,
		"resolution": "%dx%d" % [size.x, size.y],
		"sizeMatches": other_size == Vector2i.ZERO if check_size else null,
		"otherSizeFrames": other_size_frames if check_size else null,
	})


# Which scene the game is in, counted for one measured frame of ms when that is given.
func _note_scene(ms := -1.0) -> void:
	var scene_name: String = _stage.look()
	if ms >= 0.0:
		if not _scenes.has(scene_name):
			_scenes[scene_name] = {"frames": 0, "ms": 0.0}
		_scenes[scene_name].frames += 1
		_scenes[scene_name].ms += ms


func _options_size() -> Vector2i:
	var parts := str(_options.get("size", "")).split("x")
	return Vector2i(int(parts[0]), int(parts[1])) if parts.size() == 2 else Vector2i.ZERO


# --bench-subject=<n>:<name>: n is the count a sample must reach ("=<n>": be, and then a monitor's may be negative or a
# fraction, a swept value); the name may hold ":" (monitor:game/hair).
func _add_subject(value: String) -> void:
	var colon := value.find(":")
	var name := value.substr(colon + 1)
	var count := value.left(colon)
	var expected := float(count.trim_prefix("="))
	@warning_ignore("incompatible_ternary")
	_subjects.append({
		"name": name, "expected": int(expected) if expected == floorf(expected) else expected, "exact": count.begins_with("="), "monitor": name.begins_with("monitor:"),
		"samples": 0, "met": 0, "total": 0.0, "lo": INF, "hi": -INF, "members_lo": INF, "members_hi": -INF, "registered": false,
	})


# One sample of every subject: a monitor's value, or how many of a group's members are drawn and how many there are.
func _count_subjects() -> void:
	for subject in _subjects:
		var count := 0.0
		if subject.monitor:
			var monitor := StringName(subject.name.trim_prefix("monitor:"))
			if Performance.has_custom_monitor(monitor):
				count = float(Performance.get_custom_monitor(monitor))
				subject.registered = true
		else:
			var members := get_nodes_in_group(subject.name)
			for member in members:
				if _member_drawn(member):
					count += 1.0
			subject.members_lo = minf(subject.members_lo, members.size())
			subject.members_hi = maxf(subject.members_hi, members.size())
		subject.samples += 1
		subject.total += count
		subject.lo = minf(subject.lo, count)
		subject.hi = maxf(subject.hi, count)
		if _is_number(count, subject.expected) if subject.exact else count >= subject.expected:
			subject.met += 1


# Whether a monitor or count read the number expected: exactly for a whole number; a fraction as near as a 32-bit float
# holds it (a property such as a viewport's mesh_lod_threshold gives 0.1 back as 0.10000000149); is_equal_approx would
# also take 0 for a fraction under 0.00001.
func _is_number(read: float, expected: float) -> bool:
	return read == expected or (expected != floorf(expected) and absf(read - expected) <= absf(expected) * 0.000001)


func _subject_results() -> Array:
	var results := []
	for subject in _subjects:
		var samples: int = subject.samples
		var entry := {
			"name": subject.name,
			"kind": "monitor" if subject.monitor else "group",
			"expected": subject.expected,
			"exact": subject.exact,
			"samples": samples,
			"met": subject.met,
			"count": {
				"min": subject.lo if samples > 0 else 0.0,
				"avg": snappedf(subject.total / maxi(samples, 1), 0.01),
				"max": subject.hi if samples > 0 else 0.0,
			},
		}
		if subject.monitor:
			entry["registered"] = subject.registered
		else:
			entry["members"] = {"min": subject.members_lo if samples > 0 else 0.0, "max": subject.members_hi if samples > 0 else 0.0}
		results.append(entry)
	return results


# A group member is drawn when it, or a node under it, puts something on screen: the group can sit on the mesh itself or
# on a character's root. Put it on the part being measured (the hair, not the character) to count that part.
func _member_drawn(member: Node) -> bool:
	if _part_drawn(member):
		return true
	for part in member.find_children("*", "", true, false):
		if _part_drawn(part):
			return true
	return false


# Only nodes that put pixels on screen count: meshes, sprites, labels, particles, CSG and the like in 3D (lights, decals,
# notifiers and occluders do not); sprites, polygons, lines, tiles, meshes, particles, Controls that paint, and nodes whose
# script has _draw in 2D (bodies, areas, shapes, markers, notifiers and plain groupings do not).
func _part_drawn(node: Node) -> bool:
	if node is GeometryInstance3D:
		return _drawn_3d(node)
	if node is CanvasItem:
		return _drawn_2d(node)
	return false


# Drawn in 3D: something to draw, visible in the tree, in a viewport that is shown, on a layer its camera draws, not
# see-through or shadow-only, inside its visibility range (the distance from the camera to its box's centre) and with its
# box inside the camera's frustum. Not seen: occlusion culling, a mesh LOD the engine picks, a material's alpha,
# visibility_parent; a game that swaps detail itself reports what it draws as a monitor instead.
func _drawn_3d(part: GeometryInstance3D) -> bool:
	if not part.is_visible_in_tree() or not _has_content_3d(part):
		return false
	var viewport := part.get_viewport()
	var camera := viewport.get_camera_3d()
	if camera == null or not _viewport_shown(viewport) or (part.layers & camera.cull_mask) == 0:
		return false
	if part.transparency >= 1.0 or part.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
		return false
	var box := part.global_transform * part.get_aabb()
	var distance := camera.global_position.distance_to(box.get_center())
	if part.visibility_range_end > 0.0 and distance > part.visibility_range_end + part.visibility_range_end_margin:
		return false
	if part.visibility_range_begin > 0.0 and distance < part.visibility_range_begin - part.visibility_range_begin_margin:
		return false
	return _box_in_frustum(box, _frustum(camera))


func _has_content_3d(part: GeometryInstance3D) -> bool:
	if part is MeshInstance3D:
		return (part as MeshInstance3D).mesh != null
	if part is MultiMeshInstance3D:
		var multimesh := (part as MultiMeshInstance3D).multimesh
		if multimesh == null or multimesh.mesh == null:
			return false
		return multimesh.visible_instance_count > 0 or (multimesh.visible_instance_count < 0 and multimesh.instance_count > 0)
	if part is Sprite3D:
		return (part as Sprite3D).texture != null
	if part is AnimatedSprite3D:
		var frames := (part as AnimatedSprite3D).sprite_frames
		var animation := (part as AnimatedSprite3D).animation
		return frames != null and frames.has_animation(animation) and frames.get_frame_count(animation) > 0
	if part is Label3D:
		return (part as Label3D).text != ""
	if part is GPUParticles3D:
		return (part as GPUParticles3D).emitting and (part as GPUParticles3D).amount > 0
	if part is CPUParticles3D:
		return (part as CPUParticles3D).emitting and (part as CPUParticles3D).amount > 0
	return true


# A SubViewport whose picture is never updated shows nothing.
func _viewport_shown(viewport: Viewport) -> bool:
	if viewport is SubViewport:
		return (viewport as SubViewport).render_target_update_mode != SubViewport.UPDATE_DISABLED
	return true


# The camera's frustum. A headless run has a 64x64 window whatever the project says (and ignores a new size), so the
# root camera's frustum is built at the size the player's window shows (_window_size). A frustum camera's is built here
# in a window too: get_frustum() leaves out its keep_aspect, which the renderer applies. h_offset and v_offset are in
# get_camera_transform().
func _frustum(camera: Camera3D) -> Array[Plane]:
	var headless_root := _headless() and camera.get_viewport() == root
	if not headless_root and camera.projection != Camera3D.PROJECTION_FRUSTUM:
		return camera.get_frustum()
	var size := _window_size() if headless_root else camera.get_viewport().get_visible_rect().size
	var aspect := size.x / size.y
	var flip := camera.keep_aspect == Camera3D.KEEP_WIDTH
	var view: Projection
	match camera.projection:
		Camera3D.PROJECTION_ORTHOGONAL:
			view = Projection.create_orthogonal_aspect(camera.size, aspect, camera.near, camera.far, flip)
		Camera3D.PROJECTION_FRUSTUM:
			view = Projection.create_frustum_aspect(camera.size, aspect, camera.frustum_offset, camera.near, camera.far, flip)
		_:
			view = Projection.create_perspective(camera.fov, aspect, camera.near, camera.far, flip)
	var planes: Array[Plane] = []
	for i in 6:
		planes.append(camera.get_camera_transform() * view.get_projection_plane(i))
	return planes


# The 2D area a viewport shows: in a headless run, the root viewport's is the window's size (see _frustum).
func _screen(viewport: Viewport) -> Rect2:
	if _headless() and viewport == root:
		return Rect2(Vector2.ZERO, _window_size())
	return viewport.get_visible_rect()


func _headless() -> bool:
	return DisplayServer.get_name() == "headless"


# What the player's window shows, for a headless run: with a stretch mode, the project's viewport size (what the window
# shows whatever its pixels; an "expand" aspect that shows more is left out); without one, -Resolution (passed as
# --bench-size), else the project's viewport size.
func _window_size() -> Vector2:
	var base := Vector2(
		float(ProjectSettings.get_setting("display/window/size/viewport_width", 1152)),
		float(ProjectSettings.get_setting("display/window/size/viewport_height", 648)))
	var given := str(_options.get("size", ""))
	if str(ProjectSettings.get_setting("display/window/stretch/mode", "disabled")) != "disabled" or not given.contains("x"):
		return base
	return Vector2(float(given.get_slice("x", 0)), float(given.get_slice("x", 1)))


# A box is outside the frustum when all its corners lie beyond one of the planes (their normals point out of it).
func _box_in_frustum(box: AABB, planes: Array[Plane]) -> bool:
	for plane in planes:
		var outside := true
		for i in 8:
			if not plane.is_point_over(box.get_endpoint(i)):
				outside = false
				break
		if outside:
			return false
	return true


# Drawn in 2D: something to draw, visible in the tree, in a viewport that is shown, on a canvas layer its viewport draws,
# not faded out (its own and its parents' alpha), inside the viewport and inside every clip_contents Control above it.
func _drawn_2d(item: CanvasItem) -> bool:
	if not item.is_visible_in_tree():
		return false
	var local: Variant = _rect_2d(item)
	if local == null:
		return false
	var viewport := _drawing_viewport(item)
	if not _viewport_shown(viewport) or (item.visibility_layer & viewport.canvas_cull_mask) == 0:
		return false
	var alpha := item.self_modulate.a
	var node: Node = item
	while node is CanvasItem:
		alpha *= (node as CanvasItem).modulate.a
		node = node.get_parent()
	if alpha <= 0.0:
		return false
	var canvas := _canvas_transform(item, viewport)
	var on_screen: Rect2 = canvas * item.get_global_transform() * (local as Rect2)
	var visible_area := _screen(viewport)
	node = item.get_parent()
	while node is CanvasItem:
		if node is Control and (node as Control).clip_contents:
			var clip := node as Control
			visible_area = visible_area.intersection(canvas * clip.get_global_transform() * Rect2(Vector2.ZERO, clip.size))
		node = node.get_parent()
	if on_screen.has_area():
		return on_screen.intersects(visible_area)
	return visible_area.has_point(on_screen.position)


# Headless, Godot's window is 64x64 and a Camera2D lays its view out for that size. So that a count sees what the
# player's window would, a copy of the root's current Camera2D (its settings and place, synced every measured frame)
# runs in a SubViewport of the window's size that is never drawn: its canvas transform is Godot's own for that size,
# with the camera's offset, zoom, rotation, limits (a room smaller than the view is centred), drag margins and smoothing.
# A smoothed copy moves itself each frame, as the camera does: a setting is copied only when it changed (setting zoom,
# offset or a limit scrolls the camera, which would take an extra smoothing step), and its scroll is forced only when it
# starts following a camera, after align() puts its drag and smoothing where the camera is. Without position smoothing,
# Godot scrolls a camera as soon as it moves: the copy's scroll is forced on the frames the camera moved (its own
# transform notification, which would come only after the count and scroll it a second time, is off).
func _sync_window_camera() -> void:
	if not _headless():
		return
	var camera := root.get_camera_2d()
	if camera == null:
		return
	if _window_viewport == null:
		_window_viewport = SubViewport.new()
		_window_viewport.name = "HyperdotBenchWindow"
		_window_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_window_camera = Camera2D.new()
		_window_viewport.add_child(_window_camera)
		root.add_child(_window_viewport)
		_window_camera.make_current()
		_window_camera.set_notify_transform(false)
	var size := Vector2i(_window_size().round())
	if _window_viewport.size != size:
		_window_viewport.size = size
	for property in CAMERA_2D_SETTINGS:
		if property in camera and _window_camera.get(property) != camera.get(property):
			_window_camera.set(property, camera.get(property))
	# A smoothed angle is the camera's own, whatever the window's size: the copy turns to it rather than smoothing its own
	# (Godot takes a smoothing step each time the camera's transform is set, even to the same value, which a copy that
	# only sees where the camera is could not follow).
	var place := camera.global_transform
	if not camera.ignore_rotation and camera.rotation_smoothing_enabled:
		place = Transform2D(camera.get_screen_rotation(), place.get_scale(), place.get_skew(), place.origin)
	# Exact: is_equal_approx's tolerance grows with the coordinates and would miss a slow walk far from the origin, while a
	# false "moved" only scrolls the copy again, which without its own smoothing changes nothing.
	var moved := _window_camera.global_transform != place
	if moved:
		_window_camera.global_transform = place
	if camera != _window_followed:
		_window_followed = camera
		_window_camera.align()
		_window_camera.reset_smoothing()
		_window_camera.force_update_scroll()
	elif moved and not camera.position_smoothing_enabled:
		_window_camera.force_update_scroll()


# The viewport a 2D node is drawn in: the custom_viewport of the nearest CanvasLayer above it when it has one, else the
# node's own.
func _drawing_viewport(item: CanvasItem) -> Viewport:
	var node := item.get_parent()
	while node != null and not node is Viewport:
		if node is CanvasLayer:
			var layer := node as CanvasLayer
			if layer.custom_viewport is Viewport:
				return layer.custom_viewport as Viewport
			break
		node = node.get_parent()
	return item.get_viewport()


# The transform from a 2D node's canvas to the screen of the viewport it is drawn in (_drawing_viewport), as the renderer
# places it: the viewport's canvas transform, or that of the nearest CanvasLayer between the node and its viewport. A
# layer that follows the viewport comes after the viewport's transform, and its follow_viewport_scale (parallax) scales
# about the viewport's centre, not about the canvas origin as CanvasLayer.get_final_transform() has it.
func _canvas_transform(item: CanvasItem, viewport: Viewport) -> Transform2D:
	var node := item.get_parent()
	while node != null and not node is Viewport:
		if node is CanvasLayer:
			var layer := node as CanvasLayer
			if not layer.follow_viewport_enabled:
				return layer.transform
			var follow := _viewport_canvas(viewport) * layer.transform
			if layer.follow_viewport_scale != 1.0:
				var centre := _screen(viewport).get_center()
				var scale := Transform2D.IDENTITY.scaled(Vector2.ONE * layer.follow_viewport_scale)
				follow = Transform2D(0.0, centre) * scale * Transform2D(0.0, -centre) * follow
			return follow
		node = node.get_parent()
	return _viewport_canvas(viewport)


# A viewport's canvas transform; headless with a Camera2D, the root's is that of the window-sized copy of the camera
# (see _sync_window_camera).
func _viewport_canvas(viewport: Viewport) -> Transform2D:
	if _headless() and viewport == root and _window_viewport != null and root.get_camera_2d() != null:
		return _window_viewport.canvas_transform
	return viewport.canvas_transform


# What a 2D node draws, in its own coordinates, or null when it draws nothing. A zero-size rectangle is a point: its
# origin is tested.
func _rect_2d(item: CanvasItem) -> Variant:
	if item is Control:
		var control := item as Control
		if item is TextureRect and (item as TextureRect).texture == null:
			return null
		if item is Label and (item as Label).text == "":
			return null
		if (item is TextureButton and (item as TextureButton).texture_normal == null) or (item is NinePatchRect and (item as NinePatchRect).texture == null):
			return null
		var paints := item is PanelContainer or item is TabContainer or item.get_class() == "FoldableContainer"
		var plain := item.get_class() == "Control" or (item is Container and not paints)
		if plain and not item.has_method("_draw"):
			return null
		return Rect2(Vector2.ZERO, control.size)
	if item is Sprite2D:
		@warning_ignore("incompatible_ternary")
		return (item as Sprite2D).get_rect() if (item as Sprite2D).texture != null else null
	if item is AnimatedSprite2D:
		var animated := item as AnimatedSprite2D
		if animated.sprite_frames == null or not animated.sprite_frames.has_animation(animated.animation):
			return null
		var texture := animated.sprite_frames.get_frame_texture(animated.animation, animated.frame)
		if texture == null:
			return null
		var size := texture.get_size()
		return Rect2(animated.offset - (size / 2.0 if animated.centered else Vector2.ZERO), size)
	if item is Polygon2D:
		var polygon := (item as Polygon2D).polygon
		@warning_ignore("incompatible_ternary")
		return _bounds(polygon, (item as Polygon2D).offset, 0.0) if polygon.size() >= 3 else null
	if item is Line2D:
		var points := (item as Line2D).points
		@warning_ignore("incompatible_ternary")
		return _bounds(points, Vector2.ZERO, (item as Line2D).width / 2.0) if points.size() >= 2 else null
	if item is TileMapLayer:
		var layer := item as TileMapLayer
		var used := layer.get_used_rect()
		if not layer.enabled or layer.tile_set == null or not used.has_area():
			return null
		# All four corner cells: in an isometric layout the top-left and bottom-right ones line up vertically.
		var last := used.end - Vector2i.ONE
		var corners := PackedVector2Array([layer.map_to_local(used.position), layer.map_to_local(last),
			layer.map_to_local(Vector2i(last.x, used.position.y)), layer.map_to_local(Vector2i(used.position.x, last.y))])
		return _bounds(corners, Vector2.ZERO, (Vector2(layer.tile_set.tile_size) / 2.0).length())
	if item is MeshInstance2D:
		var mesh := (item as MeshInstance2D).mesh
		@warning_ignore("incompatible_ternary")
		return _flat(mesh.get_aabb()) if mesh != null else null
	if item is MultiMeshInstance2D:
		var multimesh := (item as MultiMeshInstance2D).multimesh
		if multimesh == null or multimesh.mesh == null or multimesh.instance_count == 0 or multimesh.visible_instance_count == 0:
			return null
		return _flat(multimesh.get_aabb())
	if item is GPUParticles2D:
		var gpu := item as GPUParticles2D
		@warning_ignore("incompatible_ternary")
		return gpu.visibility_rect if gpu.emitting and gpu.amount > 0 else null
	if item is CPUParticles2D:
		var cpu := item as CPUParticles2D
		@warning_ignore("incompatible_ternary")
		return Rect2() if cpu.emitting and cpu.amount > 0 else null
	if item.has_method("_draw"):
		return Rect2()
	return null


func _bounds(points: PackedVector2Array, offset: Vector2, grow: float) -> Rect2:
	var rect := Rect2(points[0] + offset, Vector2.ZERO)
	for point in points:
		rect = rect.expand(point + offset)
	return rect.grow(grow)


func _flat(box: AABB) -> Rect2:
	return Rect2(box.position.x, box.position.y, box.size.x, box.size.y)


# The camera the player sees through: the root viewport's Camera3D, else its Camera2D. A 2D camera's place is the centre of
# the screen, which is not its own position while it is smoothed or held at a limit. Cameras inside a SubViewport are not seen.
func _sample_camera(places: PackedVector3Array, kinds: PackedByteArray) -> void:
	var camera_3d := root.get_camera_3d()
	if camera_3d != null:
		places.append(camera_3d.global_position)
		kinds.append(3)
		return
	var camera_2d := root.get_camera_2d()
	if camera_2d != null:
		var centre := camera_2d.get_screen_center_position()
		places.append(Vector3(centre.x, centre.y, 0.0))
		kinds.append(2)
		return
	places.append(Vector3.ZERO)
	kinds.append(0)


# The kind of camera most frames had (3, 2, or 0 when no frame had one). Only frames seen by that kind are placed in cells.
func _main_kind(kinds: PackedByteArray) -> int:
	var counts := {0: 0, 2: 0, 3: 0}
	for k in kinds:
		counts[k] += 1
	if counts[3] == 0 and counts[2] == 0:
		return 0
	return 3 if counts[3] >= counts[2] else 2


func _place(where: Vector3, kind: int) -> Variant:
	if kind == 3:
		return [snappedf(where.x, 0.01), snappedf(where.y, 0.01), snappedf(where.z, 0.01)]
	if kind == 2:
		return [snappedf(where.x, 0.01), snappedf(where.y, 0.01)]
	return null


# Buckets frame times into a grid of cells (cell units wide, aligned to 0) by camera position, and returns the cells with
# the worst 99th-percentile frame time first: where to look first, the way a heat map of frame rate over a level is read.
func _hotspots(times: PackedFloat64Array, places: PackedVector3Array, kinds: PackedByteArray, kind: int, cell: float) -> Array:
	if kind == 0:
		return []
	var cells := {}
	for i in times.size():
		if kinds[i] != kind:
			continue
		var key := (places[i] / cell).floor()
		if not cells.has(key):
			cells[key] = []
		cells[key].append(times[i])
	var spots := []
	for key: Vector3 in cells:
		var sorted := PackedFloat64Array(cells[key])
		sorted.sort()
		spots.append({
			"centre": _place((key + Vector3(0.5, 0.5, 0.5)) * cell, kind),
			"frames": sorted.size(),
			"p99Ms": snappedf(_percentile(sorted, 0.99), 0.01),
			"maxMs": snappedf(sorted[sorted.size() - 1], 0.01),
		})
	spots.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a.p99Ms > b.p99Ms or (a.p99Ms == b.p99Ms and a.frames > b.frames))
	return spots.slice(0, MAX_HOTSPOTS)


# Average and maximum of a per-frame series, rounded to step.
func _avg_max(values: PackedFloat64Array, step: float) -> Dictionary:
	var total := 0.0
	var most := 0.0
	for v in values:
		total += v
		most = maxf(most, v)
	return {"avg": snappedf(total / maxi(values.size(), 1), step), "max": snappedf(most, step)}


# Bytes allocated per measured frame, every thread and (when "hyperdot/allocated_bytes_main" is registered) the main
# thread and the other threads: avg, p99 and max a frame, the frames that allocated anything, the total, when the first one came (seconds into
# the measured window) and the frames that allocated most.
func _allocations(bytes: PackedInt64Array, main_bytes: PackedInt64Array, stamps: PackedFloat64Array) -> Dictionary:
	var result := {"bytesPerFrame": _bytes_per_frame(bytes), "framesAllocating": 0, "totalBytes": 0, "firstAllocatingSeconds": null,
		"mainBytesPerFrame": null, "mainFramesAllocating": null, "mainTotalBytes": null, "otherBytesPerFrame": null,
		"otherFramesAllocating": null, "worstFrames": []}
	var order := []
	for i in bytes.size():
		result.totalBytes += bytes[i]
		if bytes[i] > 0:
			result.framesAllocating += 1
			order.append(i)
			if result.firstAllocatingSeconds == null:
				result.firstAllocatingSeconds = snappedf(stamps[i], 0.001)
	if not main_bytes.is_empty():
		result.mainBytesPerFrame = _bytes_per_frame(main_bytes)
		result.mainFramesAllocating = 0
		result.mainTotalBytes = 0
		for b in main_bytes:
			result.mainTotalBytes += b
			if b > 0:
				result.mainFramesAllocating += 1
		# Every other thread's share of each frame: the game's workers and the runtime's own threads alike.
		var other := PackedInt64Array()
		result.otherFramesAllocating = 0
		for i in bytes.size():
			var o := maxi(bytes[i] - main_bytes[i], 0)
			other.append(o)
			if o > 0:
				result.otherFramesAllocating += 1
		result.otherBytesPerFrame = _bytes_per_frame(other)
	order.sort_custom(func(a: int, b: int) -> bool: return bytes[a] > bytes[b] or (bytes[a] == bytes[b] and a < b))
	for i: int in order.slice(0, MAX_ALLOCATING_FRAMES):
		@warning_ignore("incompatible_ternary")
		result.worstFrames.append({"t": snappedf(stamps[i], 0.001), "bytes": bytes[i],
			"mainBytes": main_bytes[i] if not main_bytes.is_empty() else null})
	return result


func _bytes_per_frame(bytes: PackedInt64Array) -> Dictionary:
	var sorted := PackedFloat64Array()
	var total := 0.0
	for b in bytes:
		sorted.append(float(b))
		total += b
	sorted.sort()
	var count := sorted.size()
	return {"avg": snappedf(total / maxi(count, 1), 0.1), "p99": int(_percentile(sorted, 0.99)) if count > 0 else 0,
		"max": int(sorted[count - 1]) if count > 0 else 0}


# avg, p99 and max of some times in ms, and how many there were.
func _spread(values: PackedFloat64Array) -> Dictionary:
	var sorted := values.duplicate()
	sorted.sort()
	var total := 0.0
	for v in sorted:
		total += v
	return {"avg": snappedf(total / maxi(sorted.size(), 1), 0.001), "p99": snappedf(_percentile(sorted, 0.99), 0.001) if sorted.size() > 0 else 0.0,
		"max": snappedf(sorted[-1], 0.001) if sorted.size() > 0 else 0.0, "samples": sorted.size()}


func _pipelines() -> Dictionary:
	var out := {}
	for key in PIPELINE_MONITORS:
		out[key] = int(Performance.get_monitor(PIPELINE_MONITORS[key]))
	return out


func _pipeline_total(counts: Dictionary) -> int:
	var total := 0
	for key in counts:
		total += int(counts[key])
	return total


# Pipelines compiled between two readings: "total" and one count per monitor.
func _pipeline_delta(before: Dictionary, after: Dictionary) -> Dictionary:
	var out := {"total": _pipeline_total(after) - _pipeline_total(before)}
	for key in PIPELINE_MONITORS:
		out[key] = int(after[key]) - int(before[key])
	return out


func _finish(result: Dictionary) -> void:
	print("@@bench " + JSON.stringify(result))
	quit(0)


# Value at fraction q of an ascending array (nearest rank).
func _percentile(sorted: PackedFloat64Array, q: float) -> float:
	if sorted.is_empty():
		return 0.0
	return sorted[clampi(int(ceil(q * sorted.size())) - 1, 0, sorted.size() - 1)]


# Mean of the slowest fraction of frames: "1% low" FPS is 1000 / the mean of the slowest 1% of frame times.
func _slowest_mean(sorted: PackedFloat64Array, fraction: float) -> float:
	if sorted.is_empty():
		return 1000.0
	var n := maxi(1, int(ceil(sorted.size() * fraction)))
	var total := 0.0
	for i in range(sorted.size() - n, sorted.size()):
		total += sorted[i]
	return total / n


# Frames per bucket of HISTOGRAM_MS, each bucket (fromMs, toMs]; the last one has no upper bound (toMs null).
func _histogram(sorted: PackedFloat64Array) -> Array:
	var buckets := []
	var low := 0.0
	var i := 0
	for edge in HISTOGRAM_MS + [INF]:
		var n := 0
		while i < sorted.size() and sorted[i] <= edge:
			n += 1
			i += 1
		@warning_ignore("incompatible_ternary")
		buckets.append({
			"fromMs": snappedf(low, 0.01),
			"toMs": snappedf(edge, 0.01) if edge != INF else null,
			"frames": n,
			"percent": snappedf(100.0 * n / maxi(sorted.size(), 1), 0.1),
		})
		low = edge
	return buckets


func _count_over(sorted: PackedFloat64Array, ms: float) -> int:
	var n := 0
	for t in sorted:
		if t > ms:
			n += 1
	return n
