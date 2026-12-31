# Saves a PNG of each given scene after it has run for a few frames. Run by `hyperdot.ps1 shot`:
#   godot --path <project> --resolution 1920x1080 -s <this file> -- --shot-scenes=res://a.tscn,res://b.tscn --shot-frames=60 --shot-dir=<abs dir>
# It reads the viewport's own texture after the frame is drawn, so the picture has the window's real resolution (the movie
# writer is tied to the startup window size). Headless runs draw nothing, so there is no picture: run it with a display.
# With --shot-baseline=<abs dir>, each picture is compared with the same-named PNG there: it prints the share of pixels that
# changed and saves <name>.compare.png, before | after | changes in red, for a person or an agent to look at.
# With --shot-locales=fr,ar,pseudo, every scene is taken again in each locale (<name>.<locale>.png), and after each picture
# the visible text is checked for being cut off, off screen, or missing glyphs in the font it is drawn with.
# With --shot-colorvision=protan,deutan,tritan, every picture is also saved as a protanope, deuteranope or tritanope would see
# it (<name>.<kind>.png), for a person or an agent to check that nothing is told apart by colour alone.
# Every picture also gets <name>.look.json: the look values in effect when it was taken (the Environment that wins, the camera
# attributes, the visible lights, CanvasModulate, and the uniforms of shaders on Controls covering the screen), which
# `shot` compares with the Grading table of docs/STYLE.md. Prints "@@shot look <png>|<look json>".
# With --shot-foreground=<group> (art.json "foreground", default hyperdot_foreground) and nodes in that group, the frame is
# taken twice more, with and without what they draw (<name>.standout.png, <name>.background.png), so `shot` can measure
# how far they stand out from what surrounds them; then with the members drawn flat, once with all and once with each hidden,
# for their silhouettes (<name>.silhouette-*.png, which `shot` turns into <name>.silhouette.png).
# With --shot-wait=<seconds> it waits that long in real time after the frames, and with --shot-hide=<group,...> it hides
# those groups' nodes before the picture (prints "@@shot hidden <group>|<still hidden at the picture>|<shown again by the game>" after it).
# With --shot-expect=<number>:<monitor> (one per -Expect), each picture is followed by what that Performance monitor of the
# game read as it was taken, so a flag the game never read cannot pass for a result (#482):
# "@@shot expect <expected>|<read, or - when it is no number>|<registered 0/1>|<met 0/1>|<monitor>".
# After each picture it prints "@@shot window <window before>|<window at the picture>|<content scale before>|<at the picture>";
# with --shot-force-size=<WxH> it puts back that window size and the project's content scale before each scene, after its first frame
# and just before the picture.
# With --shot-flow=<res://a.flow.json,...> it plays those flows instead (flow_player.gd) and takes a picture at each "shot" step.
# "@@shot done" is printed once the last picture is measured (or the last flow played), before its scene is freed: from there
# the kit waits only a short grace for Godot to exit.
extends SceneTree

const TextFonts = preload("text_fonts.gd")

# A pixel counts as changed when a colour channel moves by more than this (0..1); small enough for a recoloured label,
# large enough to ignore compression and dithering noise.
const CHANGE_THRESHOLD := 0.1

# Machado, Oliveira and Fernandes (2009), "A Physiologically-based Model for Simulation of Color Vision Deficiency", the
# severity 1.0 (dichromat) matrices from the authors' published table, as colorspacious, colour-science and DaltonLens give
# them. Rows: simulated linear R, G, B from linear R, G, B.
const COLOR_VISION := {
	"protan": [Vector3(0.152286, 1.052583, -0.204868), Vector3(0.114503, 0.786281, 0.099216), Vector3(-0.003882, -0.048116, 1.051998)],
	"deutan": [Vector3(0.367322, 0.860646, -0.227968), Vector3(0.280085, 0.672501, 0.047413), Vector3(-0.011820, 0.042940, 0.968881)],
	"tritan": [Vector3(1.255528, -0.076749, -0.178779), Vector3(-0.078411, 0.930809, 0.147602), Vector3(0.004733, 0.691367, 0.303900)],
}

# The matrices apply to linear light, so each pixel is decoded from sRGB, multiplied, clamped and encoded again. On the GPU:
# a 1080p picture takes milliseconds here and seconds as a GDScript loop over its pixels.
const COLOR_VISION_SHADER := """
shader_type canvas_item;
render_mode unshaded;
uniform vec3 row_r;
uniform vec3 row_g;
uniform vec3 row_b;
vec3 to_linear(vec3 c) { return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c)); }
vec3 to_srgb(vec3 c) { return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c)); }
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	vec3 l = to_linear(c.rgb);
	COLOR = vec4(to_srgb(clamp(vec3(dot(row_r, l), dot(row_g, l), dot(row_b, l)), 0.0, 1.0)), c.a);
}
"""

var _options := {}
# --shot-dir and the valid kinds of --shot-colorvision.
var _dir := ""
var _kinds := PackedStringArray()
# --shot-expect: [monitor name, number it must read] for each.
var _expect := []
# Pictures still to take; at 0 "@@shot done" is printed (_count_down).
var _left := 0
# The window size and content scale size when shot.gd started (after autoloads had their first frame), and what
# --shot-force-size=<WxH> puts back (#463): the size asked for, and the content scale of the project's own settings.
var _start_size := Vector2i.ZERO
var _start_scale := Vector2i.ZERO
var _force_size := Vector2i.ZERO
var _force_scale := Vector2i.ZERO
# The children of the root window before the scene being pictured: whatever the game adds there later is its own.
var _before: Array[Node] = []


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--shot-expect="):
			var expectation := arg.trim_prefix("--shot-expect=")
			var colon := expectation.find(":")
			_expect.append([expectation.substr(colon + 1), float(expectation.left(colon))])
		elif arg.begins_with("--shot-") and arg.contains("="):
			_options[arg.get_slice("=", 0).trim_prefix("--shot-")] = arg.get_slice("=", 1)
	if DisplayServer.get_name() == "headless":
		print("@@shot error headless: there is no image without a display")
		print("@@shot done")
		quit(0)
		return
	var scenes := PackedStringArray()
	for path in str(_options.get("scenes", "")).split(",", false):
		scenes.append(path.strip_edges())
	if scenes.is_empty():
		scenes.append(str(ProjectSettings.get_setting("application/run/main_scene", "")))
	var frames := maxi(int(_options.get("frames", "60")), 1)
	_dir = str(_options.get("dir", "user://screenshots"))
	DirAccess.make_dir_recursive_absolute(_dir)
	for kind in str(_options.get("colorvision", "")).split(",", false):
		if not COLOR_VISION.has(kind.strip_edges()):
			print("@@shot error colour vision %s: not one of %s" % [kind, ", ".join(COLOR_VISION.keys())])
		elif not _kinds.has(kind.strip_edges()):
			_kinds.append(kind.strip_edges())

	var names := _shot_names(scenes)

	# The project's own locale first, then each --shot-locales entry ("pseudo" is pseudolocalization).
	var passes := PackedStringArray([""])
	passes.append_array(str(_options.get("locales", "")).split(",", false))
	var own_locale := TranslationServer.get_locale()
	var flows := str(_options.get("flow", "")).split(",", false)
	_left = passes.size() * (scenes.size() if flows.is_empty() else flows.size())
	# The window takes its size (--resolution) only once the main loop runs: in _initialize it is still the default.
	await process_frame
	# --shot-window=<WxH> (deck, #472): the window of a project that starts fullscreen or maximized gets that size.
	var window := str(_options.get("window", "")).split("x")
	if window.size() == 2 and load((get_script() as Script).resource_path.get_base_dir().path_join("stage.gd")).use_window(root, Vector2i(int(window[0]), int(window[1]))):
		await process_frame
	_start_size = root.size
	_start_scale = root.content_scale_size
	var forced := str(_options.get("force-size", "")).split("x")
	var force := forced.size() == 2
	if force:
		_force_size = Vector2i(int(forced[0]), int(forced[1]))
		_force_scale = _project_scale()
	if not flows.is_empty():
		await _take_flows(flows, passes, own_locale)
		scenes.clear()
	for pass_name in passes:
		_set_pass(pass_name, own_locale)
		for scene_path in scenes:
			var packed := load(scene_path) as PackedScene if scene_path != "" else null
			if packed == null:
				print("@@shot error %s: cannot load" % scene_path)
				_count_down()
				continue
			var monitors_before := Performance.get_custom_monitor_names()
			# --shot-force-size=<WxH>: a size an autoload or an earlier scene set does not carry into this one.
			if force and _restore_size():
				await process_frame
			var size_before := root.size
			var scale_before := root.content_scale_size
			# As a normal start does it: current_scene is set before the scene's _enter_tree and _ready run. It enters the tree at
			# the end of this frame.
			_before = root.get_children()
			var changed := change_scene_to_packed(packed)
			if changed != OK:
				print("@@shot error %s: cannot start (%s)" % [scene_path, error_string(changed)])
				_count_down()
				continue
			await process_frame
			var scene := current_scene
			for n in frames:
				await process_frame
				# ...nor one this scene sets in _ready or its first frame.
				if force and n == 0:
					_restore_size()
			await _wait()
			# A boot or splash scene hands over to another: that one is the picture. Between two scenes there is none for a frame or
			# two.
			for n in 10:
				scene = _showing(scene)
				if scene != null:
					break
				await process_frame
			await _take(scene, scene_path, str(names[scene_path]) + ("." + pass_name if pass_name != "" else ""), pass_name, size_before, scale_before, "", "", packed.resource_path)
			_count_down()
			# Both, when the game handed over while the picture was measured.
			for node: Variant in [scene, current_scene]:
				if is_instance_valid(node):
					(node as Node).queue_free()
			await process_frame
			# A monitor outlives the scene that registered it: left there, it would answer for the next scene (or stop that one
			# registering its own). Those registered before the scene, an autoload's, stay.
			_remove_monitors(monitors_before)
	_set_pass("", own_locale)
	print("@@shot done")
	quit(0)


# The scene on screen: the one shot started while it is in the tree, else the one the game went to, null between two. A game that
# changes scenes by hand may never set current_scene: then it is the newest node it added to the root window.
func _showing(started: Variant) -> Node:
	if is_instance_valid(started) and (started as Node).is_inside_tree():
		return started
	if current_scene != null:
		return current_scene
	var children := root.get_children()
	children.reverse()
	for child in children:
		if not child in _before and not child.is_queued_for_deletion():
			return child
	return null


# A scene the game went to, by its file, or by its root's name when it was built in code.
func _name_of(scene: Node) -> String:
	if scene == null:
		return "no scene"
	return scene.scene_file_path if scene.scene_file_path != "" else str(scene.name)


# --shot-wait=<seconds> (#465): real time on top of the frames, for a title card or a fade: frames run uncapped under Xvfb, so
# they are not time. The timer runs while paused and ignores the time scale.
func _wait() -> void:
	var wait := float(_options.get("wait", "0"))
	if wait > 0.0:
		await create_timer(wait, true, false, true).timeout


# Takes the picture of the scene as it is now and measures it; returns whether it was saved. For a "shot" step of a flow
# (--shot-flow), flow is its file and step the name it gives the picture.
func _take(scene: Node, scene_path: String, stem: String, pass_name: String, size_before: Vector2i, scale_before: Vector2i, flow := "", step := "", asked := "") -> bool:
	var saved := false
	var force := _force_size != Vector2i.ZERO
	# --shot-hide=<group,...> (#465): what the game draws over the subject (the hud group by default) is hidden
	# just before the picture, so a node spawned late is caught too; it stays hidden for the passes below, and is
	# shown again once this scene is done (a HUD autoload outlives the scene).
	var hidden := _hide_groups(scene)
	# ...nor one it sets later (a timer, a tween, a settings autoload): put back once more, and let a frame draw it.
	if force and _restore_size():
		await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	# asked: the file of the scene this picture is for ("" in a flow). Looked at only now: the game can change scenes up to this frame.
	if asked != "":
		scene = _showing(scene)
	var moved := asked != "" and (scene == null or scene.scene_file_path != asked)
	# A flow goes on after this picture from the moment it shows: the game waits while the picture is measured, paused and at time
	# scale 0, which also stops the timers of create_timer() (they run on while the tree is paused).
	var was_paused := paused
	var time_scale := Engine.time_scale
	if flow != "":
		paused = true
		Engine.time_scale = 0.0
	if image == null or image.is_empty():
		print("@@shot error %s: the viewport returned no image" % scene_path)
	else:
		# --shot-name-by-size=1: the picture's own size goes in its name (main.1920x1080.png), so the pictures of one scene at several
		# sizes sit side by side and a picture that is not the size asked for says so in its name.
		var sized := "%s.%dx%d" % [stem, image.get_width(), image.get_height()] if str(_options.get("name-by-size", "")) == "1" else stem
		var file := _dir.path_join(sized + ".png")
		var err := image.save_png(file)
		if err == OK:
			saved = true
			print("@@shot ok %s|%s|%d|%d|%s" % [scene_path, file, image.get_width(), image.get_height(), pass_name])
			if flow != "":
				print("@@shot flow %s|%s" % [flow, step])
			if moved:
				print("@@shot moved %s" % _name_of(scene))
			# The sizes before the scene and at the picture, so shot can tell which scene changed them (#463).
			print("@@shot window %s|%s|%s|%s" % [_size_text(size_before), _size_text(root.size), _size_text(scale_before), _size_text(root.content_scale_size)])
			_print_expected()
			# What was still hidden when the picture was drawn: a game that shows a node again every frame wins.
			for group in hidden:
				var again := 0
				for node in hidden[group]:
					if is_instance_valid(node) and node.get("visible"):
						again += 1
				print("@@shot hidden %s|%d|%d" % [group, hidden[group].size() - again, again])
			var baseline_dir := str(_options.get("baseline", ""))
			if baseline_dir != "":
				# A baseline taken before the names carried the size is still found under its old name.
				var baseline_file := baseline_dir.path_join(file.get_file())
				if not FileAccess.file_exists(baseline_file):
					baseline_file = baseline_dir.path_join(stem + ".png")
				_compare(scene_path, image, baseline_file, file.get_basename() + ".compare.png")
			_save_look(file)
			# The text check sees the hidden nodes too: cut-off HUD text in another language is still a finding.
			_set_shown(hidden, true)
			if is_instance_valid(scene):   # a flow's game may be changing scene
				_check_text(scene)
			_set_shown(hidden, false)
			if pass_name == "":
				await _save_background(scene_path, file, str(_options.get("foreground", "hyperdot_foreground")))
				await _save_silhouettes(scene_path, file, str(_options.get("foreground", "hyperdot_foreground")))
				# shot -Options (#459): the subject the options change, measured the same way.
				if str(_options.get("subject", "")) != "":
					await _save_background(scene_path, file, str(_options.get("subject", "")), "subject")
			if not _kinds.is_empty():
				await _save_color_vision(scene_path, image, file, _kinds)
		else:
			print("@@shot error %s: save_png failed (%s)" % [scene_path, error_string(err)])
	_set_shown(hidden, true)
	if flow != "":
		# The time the measuring took is over before the game goes on.
		await process_frame
		await process_frame
		# Not over a change the game made meanwhile (a node that always processes).
		if paused:
			paused = was_paused
		if Engine.time_scale == 0.0:
			Engine.time_scale = time_scale
	return saved


# --shot-flow=<res://a.flow.json,...> (#464): plays each flow, in each locale, with a picture at each of its "shot" steps. Prints
# "@@shot flow <flow>|<step's name>" after each picture's own line, and "@@shot flow-failed <flow>|<why>" for a flow that stopped:
# the steps after it took no picture.
func _take_flows(flows: PackedStringArray, passes: PackedStringArray, own_locale: String) -> void:
	var player: RefCounted = load((get_script() as Script).resource_path.get_base_dir().path_join("flow_player.gd")).new()
	player.size = _force_size if _force_size != Vector2i.ZERO else _start_size
	player.begin(self)
	var scale_size := root.content_scale_size
	var scale_factor := root.content_scale_factor
	var first := true
	for pass_name in passes:
		_set_pass(pass_name, own_locale)
		var stems := {}
		for path in flows:
			# Every flow, in every locale, starts from the same state: without what one before it saved, or the scale it set.
			if not first:
				_empty_user_folder(OS.get_user_data_dir())
				root.content_scale_size = scale_size
				root.content_scale_factor = scale_factor
			first = false
			if _force_size != Vector2i.ZERO:
				_restore_size()
			var scale_before := root.content_scale_size
			var monitors_before := Performance.get_custom_monitor_names()
			player.shoot = func(step: String) -> String:
				await _wait()
				var scene: Node = player.scene()
				if scene == null:
					return "the game is between two scenes; wait until the next one is there"
				var scene_path := scene.scene_file_path if scene.scene_file_path != "" else str(scene.name)
				# null when a script error stopped it half way.
				var saved: Variant = await _take(scene, scene_path.replace("|", "_"), step + ("." + pass_name if pass_name != "" else ""), pass_name, player.size, scale_before, path, step)
				return "" if saved == true else "the picture could not be taken"
			print("@@flow begin %s" % path)
			await player.play(path)
			# What was on screen when it stopped, or at its end when the flow asks for no picture of its own.
			# Named by its path, so that two flows of one name keep both and the name never depends on what else is played.
			var stem := path.trim_prefix("res://").trim_suffix(".flow.json").replace("/", "-")
			# "a/b" and "a-b" come out the same; a file system may not tell capitals apart either.
			var free := stem
			var number := 2
			while stems.has(free.to_lower()):
				free = "%s-%d" % [stem, number]
				number += 1
			stem = free
			stems[stem.to_lower()] = true
			if player.scene() != null and (player.failure != "" or player.pictures == 0):
				var why: String = player.failure
				var _missed: String = await player.shoot.call(stem + (".failed" if why != "" else ".end"))
			if player.failure != "":
				print("@@shot flow-failed %s|%s" % [path, player.failure])
			print("@@flow end %s %s" % [path, player.failure if player.failure != "" else "ok"])
			_count_down()
			await player.clean_up(path)
			_remove_monitors(monitors_before)
	player.end()
	# The callable holds the player it belongs to.
	player.shoot = Callable()


# Empties user://, only when it is the throwaway folder the kit made for this run: not Godot's own
# logs and shader caches, which it holds open.
func _empty_user_folder(dir: String, top := true) -> void:
	if not dir.contains("hyperdot-user-"):
		return
	for sub in DirAccess.get_directories_at(dir):
		if not (top and sub in ["logs", "shader_cache", "vulkan"]):
			_empty_user_folder(dir.path_join(sub), false)
			DirAccess.remove_absolute(dir.path_join(sub))
	for file in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(file))


# One picture (or flow) fewer to take. After the last, every picture is saved and measured: the kit gives Godot a short grace to exit
# from here, so an autoload or the last scene blocking shutdown (a thread joined in _exit_tree) cannot hold the run for its
# whole time limit (#461). A scene freed earlier, before the last picture, still can.
func _count_down() -> void:
	_left -= 1
	if _left == 0:
		print("@@shot done")


# Removes the monitors registered since `before` was read, when --shot-expect reads monitors.
func _remove_monitors(before: Array[StringName]) -> void:
	if _expect.is_empty():
		return
	for monitor in Performance.get_custom_monitor_names():
		if not before.has(monitor):
			Performance.remove_custom_monitor(monitor)


# What each --shot-expect monitor reads now. A whole number must match exactly, a fraction as near as a 32-bit float holds
# it, as bench.gd does.
func _print_expected() -> void:
	for expectation in _expect:
		var monitor: String = expectation[0]
		var expected: float = expectation[1]
		var registered := Performance.has_custom_monitor(StringName(monitor))
		var value: Variant = Performance.get_custom_monitor(StringName(monitor)) if registered else null
		var is_number := (value is int or value is float or value is bool) and is_finite(float(value))
		var read := float(value) if is_number else 0.0
		var met := is_number and (read == expected or (expected != floorf(expected) and absf(read - expected) <= absf(expected) * 0.000001))
		print("@@shot expect %s|%s|%d|%d|%s" % [str(expected), str(read) if is_number else "-", int(registered), int(met), monitor])


func _size_text(size: Vector2i) -> String:
	return "%dx%d" % [size.x, size.y]


# Puts back the size asked for and the project's content scale, and a windowed mode (a window that is fullscreen or
# maximised ignores its size), when a scene or autoload changed them. Returns whether anything changed.
func _restore_size() -> bool:
	var changed := false
	if root.mode != Window.MODE_WINDOWED:
		root.mode = Window.MODE_WINDOWED
		changed = true
	if root.size != _force_size:
		root.size = _force_size
		changed = true
	if root.content_scale_size != _force_scale:
		root.content_scale_size = _force_scale
		changed = true
	return changed


# The content scale size Godot sets from project.godot at startup: the base size when stretching, none when the stretch mode
# is disabled.
func _project_scale() -> Vector2i:
	if str(ProjectSettings.get_setting("display/window/stretch/mode", "disabled")) == "disabled":
		return Vector2i.ZERO
	return Vector2i(int(ProjectSettings.get_setting("display/window/size/viewport_width", 1152)), int(ProjectSettings.get_setting("display/window/size/viewport_height", 648)))


# Hides the visible nodes of each --shot-hide group that can be hidden (CanvasItem, CanvasLayer, Node3D), except the root of
# the scene being taken (a HUD scene shot on its own stays in its picture). Returns the nodes hidden per group, an empty list
# for a group with none, so a misspelt group shows in the result.
func _hide_groups(scene: Node) -> Dictionary:
	var hidden := {}
	for group in str(_options.get("hide", "")).split(",", false):
		var nodes := []
		for node in get_nodes_in_group(group):
			if node != scene and (node is CanvasItem or node is CanvasLayer or node is Node3D) and node.get("visible"):
				node.call("hide")
				nodes.append(node)
		hidden[group] = nodes
	return hidden


# Shows (or hides again) the nodes _hide_groups hid that still exist.
func _set_shown(hidden: Dictionary, shown: bool) -> void:
	for group in hidden:
		for node in hidden[group]:
			if is_instance_valid(node):
				node.set("visible", shown)


# The file name of each scene's picture: the scene's own name (main.tscn gives main), or, when two scenes share it
# (res://a/main.tscn and res://b/main.tscn), its path in the project with the folders joined by "_" (a_main, b_main), so
# neither picture overwrites the other.
func _shot_names(scenes: PackedStringArray) -> Dictionary:
	var by_stem := {}
	for scene_path in scenes:
		var stem := scene_path.get_file().get_basename()
		if not by_stem.has(stem):
			by_stem[stem] = []
		if not by_stem[stem].has(scene_path):
			by_stem[stem].append(scene_path)
	var names := {}
	var taken := {}
	for scene_path in scenes:
		if names.has(scene_path):
			continue
		var name := scene_path.get_file().get_basename()
		if by_stem[name].size() > 1:
			name = scene_path.trim_prefix("res://").get_basename().replace("/", "_").replace(":", "_")
		var unique := name
		var n := 2
		while taken.has(unique):
			unique = "%s_%d" % [name, n]
			n += 1
		taken[unique] = true
		names[scene_path] = unique
	return names


# Compares a fresh screenshot with its baseline at quarter resolution (fast in GDScript, and enough to see what moved) and saves
# before | after | changes side by side. Prints "@@shot compare <scene>|<compare png>|<percent changed>|<size changed 0/1>".
func _compare(scene_path: String, after: Image, baseline_file: String, compare_file: String) -> void:
	if not FileAccess.file_exists(baseline_file):
		print("@@shot compare %s|-|-1|0" % scene_path)
		return
	var before := Image.load_from_file(baseline_file)
	if before == null or before.is_empty():
		print("@@shot error %s: cannot read baseline %s" % [scene_path, baseline_file])
		return
	var size_changed := before.get_size() != after.get_size()
	@warning_ignore("integer_division")
	var w := maxi(after.get_width() / 4, 1)
	@warning_ignore("integer_division")
	var h := maxi(after.get_height() / 4, 1)
	var a := after.duplicate() as Image
	var b := before.duplicate() as Image
	for img in [a, b]:
		img.convert(Image.FORMAT_RGBA8)
		img.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var diff := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var changed := 0
	for y in h:
		for x in w:
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			if absf(ca.r - cb.r) > CHANGE_THRESHOLD or absf(ca.g - cb.g) > CHANGE_THRESHOLD or absf(ca.b - cb.b) > CHANGE_THRESHOLD:
				changed += 1
				diff.set_pixel(x, y, Color(1, 0, 0))
			else:
				var grey := ca.get_luminance() * 0.4
				diff.set_pixel(x, y, Color(grey, grey, grey))
	var sheet := Image.create(w * 3 + 8, h, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(1, 1, 1))
	sheet.blit_rect(b, Rect2i(0, 0, w, h), Vector2i(0, 0))
	sheet.blit_rect(a, Rect2i(0, 0, w, h), Vector2i(w + 4, 0))
	sheet.blit_rect(diff, Rect2i(0, 0, w, h), Vector2i(w * 2 + 8, 0))
	sheet.save_png(compare_file)
	print("@@shot compare %s|%s|%.2f|%d" % [scene_path, compare_file, 100.0 * changed / (w * h), 1 if size_changed else 0])


# Saves <name>.<kind>.png for each kind, all drawn in one frame: one SubViewport per kind shows the screenshot through the
# shader above, pixel for pixel. Prints "@@shot vision <scene>|<png>|<kind>".
func _save_color_vision(scene_path: String, image: Image, file: String, kinds: PackedStringArray) -> void:
	var shader := Shader.new()
	shader.code = COLOR_VISION_SHADER
	var texture := ImageTexture.create_from_image(image)
	var views: Array[SubViewport] = []
	for kind in kinds:
		var view := SubViewport.new()
		view.size = image.get_size()
		view.disable_3d = true
		view.transparent_bg = false
		view.render_target_update_mode = SubViewport.UPDATE_ONCE
		var sprite := Sprite2D.new()
		sprite.centered = false
		sprite.texture = texture
		sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var material := ShaderMaterial.new()
		material.shader = shader
		var rows: Array = COLOR_VISION[kind]
		material.set_shader_parameter("row_r", rows[0])
		material.set_shader_parameter("row_g", rows[1])
		material.set_shader_parameter("row_b", rows[2])
		sprite.material = material
		view.add_child(sprite)
		root.add_child(view)
		views.append(view)
	await RenderingServer.frame_post_draw
	for i in kinds.size():
		var simulated := views[i].get_texture().get_image()
		var out := file.get_basename() + "." + kinds[i] + ".png"
		if simulated == null or simulated.is_empty():
			print("@@shot error %s: the %s picture came back empty" % [scene_path, kinds[i]])
		elif simulated.save_png(out) != OK:
			print("@@shot error %s: save_png failed for %s" % [scene_path, out])
		else:
			print("@@shot vision %s|%s|%s" % [scene_path, out, kinds[i]])
		views[i].queue_free()


# With nodes in the foreground group (the characters, pickups: what must read against the level), two more frames, taken
# back to back with the tree paused and temporal antialiasing and upscaling off (their jitter and history would change
# every edge between frames): <name>.standout.png as drawn and <name>.background.png with the group's drawing hidden. The
# kit compares the two to find the foreground's pixels and the ring around them. Only what the group draws is hidden: each
# CanvasItem's own drawing (self_modulate, so lights, occluders and a container's layout stay as they are) and each
# GeometryInstance3D's own render instance (so a light it carries keeps shining; its shadow goes with it; transparency 1
# hides nothing under the Compatibility renderer). Prints
# "@@shot foreground <png>|<standout png>|<background png>|<group>|<drawn nodes>", or "@@shot foreground-empty <png>|<group>"
# when the group draws nothing visible. With kind "subject" (shot -Options) the same, as "@@shot subject ...", the frames
# named <name>.subject.png and <name>.subject-without.png, and "@@shot subject-empty" also for a group with no nodes.
func _save_background(scene_path: String, file: String, group: String, kind := "foreground") -> void:
	var members := get_nodes_in_group(group)
	if members.is_empty():
		if kind == "subject":
			print("@@shot subject-empty %s|%s" % [file, group])
		return
	var drawn := []
	for member in members:
		for node in [member] + member.find_children("*", "", true, false):
			if node is Light2D or node is LightOccluder2D:
				continue
			if node is CanvasItem and (node as CanvasItem).is_visible_in_tree() and not drawn.has(node):
				drawn.append(node)
			elif node is GeometryInstance3D and (node as GeometryInstance3D).is_visible_in_tree() and not drawn.has(node):
				drawn.append(node)
	if drawn.is_empty():
		print("@@shot %s-empty %s|%s" % [kind, file, group])
		return
	var was_paused := paused
	var taa := root.use_taa
	var scaling := root.scaling_3d_mode
	paused = true
	root.use_taa = false
	root.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	await process_frame
	await RenderingServer.frame_post_draw
	await process_frame
	await RenderingServer.frame_post_draw
	var with_group := root.get_texture().get_image()
	var saved := []
	for node in drawn:
		if node is CanvasItem:
			saved.append((node as CanvasItem).self_modulate)
			(node as CanvasItem).self_modulate = Color((node as CanvasItem).self_modulate, 0.0)
		else:
			saved.append(true)
			RenderingServer.instance_set_visible((node as GeometryInstance3D).get_instance(), false)
	await process_frame
	await RenderingServer.frame_post_draw
	var without_group := root.get_texture().get_image()
	for i in drawn.size():
		if not is_instance_valid(drawn[i]):
			continue
		if drawn[i] is CanvasItem:
			(drawn[i] as CanvasItem).self_modulate = saved[i]
		else:
			RenderingServer.instance_set_visible((drawn[i] as GeometryInstance3D).get_instance(), (drawn[i] as GeometryInstance3D).is_visible_in_tree())
	root.use_taa = taa
	root.scaling_3d_mode = scaling
	paused = was_paused
	var with_file := file.get_basename() + (".standout.png" if kind == "foreground" else ".subject.png")
	var out := file.get_basename() + (".background.png" if kind == "foreground" else ".subject-without.png")
	if with_group == null or without_group == null or with_group.save_png(with_file) != OK or without_group.save_png(out) != OK:
		print("@@shot error %s: the pictures with and without the %s group could not be saved" % [scene_path, group])
		return
	print("@@shot %s %s|%s|%s|%s|%d" % [kind, file, with_file, out, group, drawn.size()])


# What a node draws: itself and the CanvasItems and GeometryInstance3Ds under it that are visible, lights and occluders left out.
func _drawn_under(member: Node) -> Array:
	var drawn := []
	for node in [member] + member.find_children("*", "", true, false):
		if node is Light2D or node is LightOccluder2D:
			continue
		if (node is CanvasItem and (node as CanvasItem).is_visible_in_tree()) or (node is GeometryInstance3D and (node as GeometryInstance3D).is_visible_in_tree()):
			drawn.append(node)
	return drawn


# The silhouette pass (#418): what each member of the foreground group (the first SILHOUETTE_MEMBERS) shows of itself on
# screen, for the kit to paint each in a flat colour on black (<name>.silhouette.png) and measure: how big each is, and
# which ones touch, so their shapes merge into one. For the whole pass each member is drawn in its own flat colour (an
# unshaded material_override in 3D, a canvas shader that keeps the alpha in 2D; Sprite3D and Label3D keep their own, which
# their alpha needs), so a member as dark as what is behind it still shows its whole shape and one member in front of
# another still differs from it, and shadows are off (a hidden member would take its shadow with it). With the tree paused
# and temporal antialiasing off, one frame with everything, then one per member with that member hidden, as
# _save_background hides the group. Saves <name>.silhouette-base.png and <name>.silhouette-<i>.png and prints
# "@@shot silhouette <png>|<group>|<member names, JSON>"; the kit deletes those pictures once it has measured them.
const SILHOUETTE_MEMBERS := 12
# The same colours as Silhouettes.Colours in tools/Palette.cs.
const SILHOUETTE_COLOURS := [Color8(255, 0, 0), Color8(0, 255, 0), Color8(0, 0, 255), Color8(255, 255, 0), Color8(255, 0, 255),
	Color8(0, 255, 255), Color8(255, 128, 0), Color8(128, 0, 255), Color8(0, 255, 128), Color8(255, 0, 128), Color8(128, 255, 0),
	Color8(0, 128, 255)]
const FLAT_CANVAS_SHADER := """
shader_type canvas_item;
render_mode unshaded;
uniform vec3 flat_colour : source_color;
void fragment() { COLOR.rgb = flat_colour; }
"""


# What member draws itself: _drawn_under less what other members under it draw (a weapon in the group, held by an
# enemy in the group, is the weapon's).
func _own_drawn(member: Node, candidates: Array) -> Array:
	var own := []
	for node in _drawn_under(member):
		var inner := false
		for other in candidates:
			if other != member and member.is_ancestor_of(other) and (other == node or other.is_ancestor_of(node)):
				inner = true
		if not inner:
			own.append(node)
	return own


func _save_silhouettes(scene_path: String, file: String, group: String) -> void:
	var candidates := get_nodes_in_group(group)
	var members := []
	var owned := []
	for member in candidates:
		var own := _own_drawn(member, candidates)
		if members.size() < SILHOUETTE_MEMBERS and not own.is_empty():
			members.append(member)
			owned.append(own)
	if members.is_empty():
		return
	var names := []
	for member in members:
		names.append(str(member.get_path()).trim_prefix("/root/"))
	# Each drawn node's own shadow setting and material, put back at the end.
	var flat := {}
	var canvas_shader := Shader.new()
	canvas_shader.code = FLAT_CANVAS_SHADER
	for i in members.size():
		var colour: Color = SILHOUETTE_COLOURS[i % SILHOUETTE_COLOURS.size()]
		for node in owned[i]:
			if flat.has(node):
				continue
			if node is GeometryInstance3D:
				var geometry := node as GeometryInstance3D
				flat[node] = [geometry.cast_shadow, geometry.material_override]
				geometry.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				if not (node is SpriteBase3D or node is Label3D):
					var material := StandardMaterial3D.new()
					material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
					material.albedo_color = colour
					geometry.material_override = material
			else:
				var item := node as CanvasItem
				flat[node] = [item.material]
				var material := ShaderMaterial.new()
				material.shader = canvas_shader
				material.set_shader_parameter("flat_colour", colour)
				item.material = material
	var was_paused := paused
	var taa := root.use_taa
	var scaling := root.scaling_3d_mode
	paused = true
	root.use_taa = false
	root.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	await process_frame
	await RenderingServer.frame_post_draw
	await process_frame
	await RenderingServer.frame_post_draw
	var stem := file.get_basename() + ".silhouette"
	var saved_ok := root.get_texture().get_image().save_png(stem + "-base.png") == OK
	for i in members.size():
		var drawn: Array = owned[i]
		var saved := []
		for node in drawn:
			if node is CanvasItem:
				saved.append((node as CanvasItem).self_modulate)
				(node as CanvasItem).self_modulate = Color((node as CanvasItem).self_modulate, 0.0)
			else:
				saved.append(true)
				RenderingServer.instance_set_visible((node as GeometryInstance3D).get_instance(), false)
		await process_frame
		await RenderingServer.frame_post_draw
		saved_ok = saved_ok and root.get_texture().get_image().save_png("%s-%d.png" % [stem, i]) == OK
		for j in drawn.size():
			if not is_instance_valid(drawn[j]):
				continue
			if drawn[j] is CanvasItem:
				(drawn[j] as CanvasItem).self_modulate = saved[j]
			else:
				RenderingServer.instance_set_visible((drawn[j] as GeometryInstance3D).get_instance(), (drawn[j] as GeometryInstance3D).is_visible_in_tree())
	for node in flat:
		if not is_instance_valid(node):
			continue
		if node is GeometryInstance3D:
			(node as GeometryInstance3D).cast_shadow = flat[node][0]
			(node as GeometryInstance3D).material_override = flat[node][1]
		else:
			(node as CanvasItem).material = flat[node][0]
	root.use_taa = taa
	root.scaling_3d_mode = scaling
	paused = was_paused
	if not saved_ok:
		for i in range(-1, members.size()):
			var frame := stem + ("-base.png" if i < 0 else "-%d.png" % i)
			if FileAccess.file_exists(frame):
				DirAccess.remove_absolute(frame)
		print("@@shot error %s: the silhouette pictures of the %s group could not be saved" % [scene_path, group])
		return
	print("@@shot silhouette %s|%s|%s" % [file, group, JSON.stringify(names)])


# The project's rendering settings a look records (#407, #408), by the name a Grading row gives them (Project.<name>); the
# same list as Art.ps1's ArtProjectSettings.
const PROJECT_SETTINGS := {
	"use_physical_light_units": "lights_and_shadows/use_physical_light_units",
	"contact_shadow": "lights_and_shadows/contact_shadow/enabled",
	"contact_shadow_length": "lights_and_shadows/contact_shadow/shadow_length",
	"directional_shadow_size": "lights_and_shadows/directional_shadow/size",
	"directional_soft_shadow_quality": "lights_and_shadows/directional_shadow/soft_shadow_filter_quality",
	"positional_shadow_atlas_size": "lights_and_shadows/positional_shadow/atlas_size",
	"positional_soft_shadow_quality": "lights_and_shadows/positional_shadow/soft_shadow_filter_quality",
	"specular_occlusion": "reflections/specular_occlusion/enabled",
	"roughness_limiter": "anti_aliasing/screen_space_roughness_limiter/enabled",
	"roughness_limiter_amount": "anti_aliasing/screen_space_roughness_limiter/amount",
	"roughness_limiter_limit": "anti_aliasing/screen_space_roughness_limiter/limit",
	"reflection_atlas_size": "reflections/reflection_atlas/reflection_size",
	"reflection_atlas_count": "reflections/reflection_atlas/reflection_count",
	"msaa_3d": "anti_aliasing/quality/msaa_3d",
	"msaa_2d": "anti_aliasing/quality/msaa_2d",
	"screen_space_aa": "anti_aliasing/quality/screen_space_aa",
	"use_taa": "anti_aliasing/quality/use_taa",
	"use_debanding": "anti_aliasing/quality/use_debanding",
	"scaling_3d_mode": "scaling_3d/mode",
	"scaling_3d_scale": "scaling_3d/scale",
	"fsr_sharpness": "scaling_3d/fsr_sharpness",
}
# The anti-aliasing and 3D scaling settings (#414) are recorded as the 3D view has them, not as the project sets them:
# a settings menu or a dynamic resolution node changes the viewport's own. The viewport property of each.
const VIEW_SETTINGS := {
	"msaa_3d": "msaa_3d",
	"msaa_2d": "msaa_2d",
	"screen_space_aa": "screen_space_aa",
	"use_taa": "use_taa",
	"use_debanding": "use_debanding",
	"scaling_3d_mode": "scaling_3d_mode",
	"scaling_3d_scale": "scaling_3d_scale",
	"fsr_sharpness": "fsr_sharpness",
}


# The values that decide the look of this frame, whoever set them: a value a scene sets and a script or a grade preset
# later overrides shows here with the value that won. Saved as <png name>.look.json.
func _save_look(file: String) -> void:
	var look := {}
	# The 3D view: the root's, or the first SubViewport with a camera (3D drawn into a SubViewport, as pixel-art 3D is).
	var view: Viewport = root
	if root.get_camera_3d() == null:
		for sub in root.find_children("*", "SubViewport", true, false):
			if (sub as SubViewport).get_camera_3d() != null:
				view = sub
				break
	var camera := view.get_camera_3d()
	var world := view.find_world_3d()
	var environment: Environment = null
	var source := ""
	if camera != null and camera.environment != null:
		environment = camera.environment
		source = "Camera3D %s" % root.get_path_to(camera)
	elif world != null and world.environment != null:
		environment = world.environment
		source = "WorldEnvironment"
	elif camera != null and world != null and world.fallback_environment != null:
		# The project's default environment applies to a 3D view; a 2D picture with no WorldEnvironment has none.
		environment = world.fallback_environment
		source = "the project's default environment"
	@warning_ignore("incompatible_ternary")
	look["environment"] = {"source": source, "values": _look_values(environment)} if environment != null else null
	var attributes: CameraAttributes = null
	if camera != null and camera.attributes != null:
		attributes = camera.attributes
	elif world != null and world.camera_attributes != null:
		attributes = world.camera_attributes
	@warning_ignore("incompatible_ternary")
	look["cameraAttributes"] = {"class": attributes.get_class(), "values": _look_values(attributes)} if attributes != null else null
	var lights := []
	for light in root.find_children("*", "Light3D", true, false) + root.find_children("*", "Light2D", true, false):
		if light.is_visible_in_tree():
			var light_values := _look_values(light)
			if light is DirectionalLight3D:
				# Where the sun is, so a Grading row can hold the key light's angle (#407): elevation above the horizon and
				# azimuth (0 toward -Z, 90 toward +X), in degrees, of the direction the light comes from.
				light_values.merge(_sun_angles(-(light as Node3D).global_transform.basis.z))
			lights.append({"class": light.get_class(), "path": str(root.get_path_to(light)), "values": light_values})
	look["lights"] = lights
	# Global illumination (#407): the GI nodes and reflection probes (#408) in the scene (SDFGI and SSIL are Environment
	# values), the sky's material, and the project's light, shadow and reflection settings.
	var gi := []
	for node in root.find_children("*", "LightmapGI", true, false) + root.find_children("*", "VoxelGI", true, false) + root.find_children("*", "ReflectionProbe", true, false):
		if (node as Node3D).is_visible_in_tree():
			gi.append({"class": node.get_class(), "path": str(root.get_path_to(node)), "values": _look_values(node)})
	look["gi"] = gi
	var sky_material: Material = null
	# The sky material classes art reads from scene files; a ShaderMaterial sky has no Grading row.
	if environment != null and environment.sky != null and environment.sky.sky_material != null and environment.sky.sky_material.get_class().ends_with("SkyMaterial"):
		sky_material = environment.sky.sky_material
	@warning_ignore("incompatible_ternary")
	look["sky"] = {"class": sky_material.get_class(), "values": _look_values(sky_material)} if sky_material != null else null
	# FogVolume nodes (#411), each with its FogMaterial's values (a fog ShaderMaterial has none here).
	var fog_volumes := []
	for node in root.find_children("*", "FogVolume", true, false):
		if (node as Node3D).is_visible_in_tree():
			var fog_values := _look_values(node)
			if (node as FogVolume).material is FogMaterial:
				fog_values.merge(_look_values((node as FogVolume).material), true)
			fog_volumes.append({"class": "FogVolume", "path": str(root.get_path_to(node)), "values": fog_values})
	look["fogVolumes"] = fog_volumes
	var project := {}
	var hints := {}
	for property in ProjectSettings.get_property_list():
		hints[property["name"]] = property
	for name in PROJECT_SETTINGS:
		var setting: String = "rendering/" + PROJECT_SETTINGS[name]
		var property: Dictionary = hints.get(setting, {})
		project[name] = _look_value(ProjectSettings.get_setting(setting), int(property.get("hint", 0)), str(property.get("hint_string", "")))
	var view_hints := {}
	for property in view.get_property_list():
		view_hints[property["name"]] = property
	for name in VIEW_SETTINGS:
		var property: Dictionary = view_hints.get(VIEW_SETTINGS[name], {})
		project[name] = _look_value(view.get(VIEW_SETTINGS[name]), int(property.get("hint", 0)), str(property.get("hint_string", "")))
	look["project"] = {"values": project}
	var modulates := []
	for modulate in root.find_children("*", "CanvasModulate", true, false):
		if modulate.is_visible_in_tree():
			modulates.append({"path": str(root.get_path_to(modulate)), "values": {"color": _look_value(modulate.color, 0, "")}})
	look["canvasModulate"] = modulates
	# A shader on a Control that covers the whole window is a full-screen pass: a grade, a vignette, a palette shift. Controls
	# are placed in the visible rect (the base size under a stretch mode), not in window pixels.
	var screen := root.get_visible_rect()
	var shaders := []
	for item in root.find_children("*", "Control", true, false):
		var material := (item as Control).material as ShaderMaterial
		if material == null or material.shader == null or not item.is_visible_in_tree():
			continue
		if not (item as Control).get_global_rect().grow(1.0).encloses(screen):
			continue
		var shader_path := material.shader.resource_path
		var uniforms := {}
		for uniform in material.shader.get_shader_uniform_list():
			if int(uniform.get("usage", 0)) & (PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP | PROPERTY_USAGE_CATEGORY):
				continue
			var value = material.get_shader_parameter(uniform["name"])
			if value == null:
				value = RenderingServer.shader_get_parameter_default(material.shader.get_rid(), uniform["name"])
			var encoded = _look_value(value, int(uniform.get("hint", 0)), str(uniform.get("hint_string", "")))
			if encoded != null:
				uniforms[uniform["name"]] = encoded
		# A shader saved inside a scene has no file name of its own: it is named by its node, as Shader:<node name>.<uniform>.
		var shader_name := shader_path.get_file().get_basename() if shader_path != "" and not shader_path.contains("::") else str(item.name)
		shaders.append({"shader": shader_name, "file": shader_path, "path": str(root.get_path_to(item)), "uniforms": uniforms})
	look["shaders"] = shaders
	var out := file.get_basename() + ".look.json"
	var handle := FileAccess.open(out, FileAccess.WRITE)
	if handle == null:
		print("@@shot error %s: cannot write %s" % [file, out])
		return
	handle.store_string(JSON.stringify(look))
	handle.close()
	print("@@shot look %s|%s" % [file, out])


func _sun_angles(towards: Vector3) -> Dictionary:
	var from := -towards.normalized()
	var elevation := rad_to_deg(asin(clampf(from.y, -1.0, 1.0)))
	var azimuth := fposmod(rad_to_deg(atan2(from.x, -from.z)), 360.0)
	# Straight up or down the azimuth is noise: 0, as art gives it.
	if absf(elevation) >= 89.99:
		azimuth = 0.0
	return {"elevation": snappedf(elevation, 0.01), "azimuth": snappedf(azimuth, 0.01)}


# The stored properties of an object that a Grading row can name: numbers, flags, enums (by name, lower case), colours
# (#RRGGBB, or #RRGGBBAA when not opaque; an HDR colour is clamped) and resources (their path).
func _look_values(object: Object) -> Dictionary:
	var values := {}
	for property in object.get_property_list():
		var name: String = property["name"]
		if not (int(property["usage"]) & PROPERTY_USAGE_STORAGE) or name.begins_with("resource_") or name == "script":
			continue
		var encoded = _look_value(object.get(name), int(property["hint"]), str(property["hint_string"]))
		if encoded != null:
			values[name] = encoded
	return values


func _look_value(value, hint: int, hint_string: String):
	match typeof(value):
		TYPE_BOOL:
			return value
		TYPE_FLOAT:
			# Stored as 32-bit floats: 0.01 reads back as 0.00999999977648258.
			return snappedf(value, 0.000001)
		TYPE_INT:
			if hint == PROPERTY_HINT_ENUM:
				var next := 0
				for entry in hint_string.split(","):
					var parts := entry.split(":")
					var number := int(parts[1]) if parts.size() > 1 else next
					if number == value:
						return parts[0].strip_edges().to_lower()
					next = number + 1
			return value
		TYPE_COLOR:
			return "#" + (value as Color).to_html((value as Color).a < 1.0).to_upper()
		TYPE_OBJECT:
			if value is Resource:
				return (value as Resource).resource_path if (value as Resource).resource_path != "" else (value as Resource).get_class()
	return null


# A locale ("fr", "ar_EG") or "pseudo": the project's text accented, 40% longer (German and Finnish run about 30% longer than
# English) and in [brackets], so a cut-off end or a hard-coded string shows at a glance. "" restores the project's own.
func _set_pass(pass_name: String, own_locale: String) -> void:
	var pseudo := pass_name == "pseudo"
	if pseudo:
		ProjectSettings.set_setting("internationalization/pseudolocalization/expansion_ratio", 0.4)
		ProjectSettings.set_setting("internationalization/pseudolocalization/replace_with_accents", true)
		ProjectSettings.set_setting("internationalization/pseudolocalization/prefix", "[")
		ProjectSettings.set_setting("internationalization/pseudolocalization/suffix", "]")
	TranslationServer.set_locale(own_locale if pass_name == "" or pseudo else pass_name)
	TranslationServer.pseudolocalization_enabled = pseudo
	TranslationServer.reload_pseudolocalization()
	if pass_name != "" and not pseudo and not TranslationServer.get_loaded_locales().has(pass_name) \
			and not TranslationServer.get_loaded_locales().has(pass_name.get_slice("_", 0)):
		print("@@shot error locale %s: no translation for it is loaded (internationalization/locale/translations)" % pass_name)


# Visible text that is cut off, partly off screen, or has characters none of the fonts it is drawn with has (a system font may
# draw them on this machine, but not on a player's). Prints "@@shot text <node>|<kind>|<detail>".
func _check_text(node: Node) -> void:
	var screen := root.get_visible_rect()
	# Pseudolocalization's own letters are not the game's: its fonts need not have them. Godot also accents the letters inside
	# BBCode tags, which then show as text: such a label is checked in the other passes only.
	var pseudo := TranslationServer.pseudolocalization_enabled
	var made_up := str(TranslationServer.pseudolocalize("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")) + "[]_" if pseudo else ""
	var reported := 0
	var stack: Array[Node] = [node]
	while not stack.is_empty() and reported < 50:
		var n: Node = stack.pop_back()
		for child in n.get_children():
			stack.push_back(child)
		var control := n as Control
		if control == null or not control.is_visible_in_tree():
			continue
		var runs := TextFonts.runs(control)
		if runs.is_empty():
			continue
		var shown := "".join(runs.map(func(run): return run["text"])) if control is RichTextLabel else str(runs[0]["text"])
		var where := str(node.get_path_to(control))
		var problems := PackedStringArray()
		var rect := _text_rect(control)
		if rect.intersects(screen) and not screen.encloses(rect):
			problems.append("off screen|%s" % _quote(shown))
		var tags_broken: bool = pseudo and control is RichTextLabel and control.get("bbcode_enabled") and control.atr(str(control.get("text"))).count("[") > 1
		var cut := "" if tags_broken else _cut_off(control, runs[0])
		if cut != "":
			problems.append("cut off|%s: %s" % [cut, _quote(shown)])
		var missing := ""
		var lacking := shown
		for run in ([] if tags_broken else runs):
			var text: String = run["text"]
			for i in text.length():
				var code := text.unicode_at(i)
				if code > 32 and not _is_format_char(code) and not made_up.contains(char(code)) and not missing.contains(char(code)) and not _can_draw(run, code):
					if missing == "":
						lacking = text
					missing += char(code)
		if missing != "":
			problems.append("missing glyphs|%s in %s" % [_quote(missing), _quote(lacking)])
		for problem in problems:
			print("@@shot text %s|%s" % [where, problem])
			reported += 1


# Whether the run's font has the character. Of rich text filled by code, which font draws what is unknown: any of the label's
# fonts will do, and private-use characters (icon fonts) come from one pushed in code.
func _can_draw(run: Dictionary, code: int) -> bool:
	if run.has("fonts"):
		return (code >= 0xE000 and code <= 0xF8FF) or code >= 0xF0000 or (run["fonts"] as Array).any(func(font): return (font as Font).has_char(code))
	return (run["font"] as Font).has_char(code)


# Where a control's text has to be on screen: its rectangle, for rich text without the empty room under it. What scrolls is
# reached by scrolling, so there the scrolling box has to be.
func _text_rect(control: Control) -> Rect2:
	var rect := control.get_global_rect()
	var rich := control as RichTextLabel
	if rich != null and rich.is_finished() and rich.vertical_alignment == VERTICAL_ALIGNMENT_TOP:
		var used := (rich.get_content_height() + rich.get_theme_stylebox("normal").get_minimum_size().y) * rich.get_global_transform().get_scale().y
		rect.size.y = minf(rect.size.y, used)
	var parent := control.get_parent()
	while parent != null:
		if parent is ScrollContainer:
			rect = (parent as Control).get_global_rect()
		parent = parent.get_parent()
	return rect


# How a control's text is cut off, or "". Text that scrolls (a RichTextLabel with its scroll bar or scrolled by code, a field
# the player types in, a list) is not cut off.
func _cut_off(control: Control, run: Dictionary) -> String:
	var style := control.get_theme_stylebox("normal")
	var margins := style.get_minimum_size() if style else Vector2.ZERO
	if control is RichTextLabel:
		var rich := control as RichTextLabel
		if not rich.is_finished() or not rich.clip_contents or rich.get_v_scroll_bar().value > 0.0:
			return ""   # still laid out on its thread, drawn outside its box, or scrolled by code
		# A box a few pixels short of the line height loses only the empty room under the letters.
		if not rich.scroll_active and rich.get_content_height() - (run["font"] as Font).get_descent(run["size"]) > rich.size.y - margins.y:
			return "needs %d px of height, has %d" % [rich.get_content_height(), floori(rich.size.y - margins.y)]
		if rich.autowrap_mode == TextServer.AUTOWRAP_OFF and rich.get_content_width() > rich.size.x - margins.x + 1.0:
			return "needs %d px, has %d" % [rich.get_content_width(), floori(rich.size.x - margins.x)]
		return ""
	var label := control as Label
	if label != null and label.autowrap_mode != TextServer.AUTOWRAP_OFF:
		return "%d of %d lines show" % [label.get_visible_line_count(), label.get_line_count()] if label.get_visible_line_count() < label.get_line_count() else ""
	var clips := false
	if control is Label or (control is Button and (control as Button).autowrap_mode == TextServer.AUTOWRAP_OFF):
		clips = control.get("clip_text") or int(control.get("text_overrun_behavior")) != TextServer.OVERRUN_NO_TRIMMING
	elif control is LinkButton:
		clips = (control as LinkButton).text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING
	elif control is LineEdit:
		clips = (control as LineEdit).text == "" or not (control as LineEdit).editable
	if not clips:
		return ""
	var room := control.size.x - margins.x
	var needed := 0.0
	for line in str(run["text"]).split("\n"):
		needed = maxf(needed, (run["font"] as Font).get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, run["size"]).x)
	return "needs %d px, has %d" % [ceili(needed), floori(room)] if needed > room + 1.0 else ""


func _quote(text: String) -> String:
	var flat := text.replace("\n", " ").replace("|", "/")
	return "\"%s\"" % (flat.left(60) + "..." if flat.length() > 60 else flat)


# Zero-width and direction marks, variation selectors and the BOM: invisible, so no font needs a glyph for them.
func _is_format_char(code: int) -> bool:
	return (code >= 0x200B and code <= 0x200F) or (code >= 0x202A and code <= 0x202E) or (code >= 0x2066 and code <= 0x2069) \
		or (code >= 0xFE00 and code <= 0xFE0F) or code == 0xFEFF