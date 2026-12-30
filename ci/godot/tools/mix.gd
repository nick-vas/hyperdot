# Measures each audio bus while the game plays, for `hyperdot.ps1 audio -Mix` (#356, docs/audio.md):
#   HYPERDOT_MIX_SCENE=<res path> HYPERDOT_MIX_WINDOW_MS=100 HYPERDOT_MIX_FRAMES=<frames> \
#   godot --path <project> --write-movie <file> --fixed-fps 60 --quit-after <frames + 1> -s <this file> -- [game args]
# The scene (the project's main scene unless HYPERDOT_MIX_SCENE names one) starts as Godot starts it: change_scene_to_packed,
# so current_scene is set before its _ready and an early change_scene frees it. The kit's settings come from the
# environment, so the game's own arguments are untouched. Every frame each bus gets an AudioEffectCapture at the end of its
# effects if it has none of the wrapper's (buses the game adds, renames or loads with set_bus_layout too), and the captured
# power is added to the bus's window in the mix: times its fader and every fader on its way to Master at that moment, zero
# while it or one of them is muted. As the frame after the last measured one starts (every
# measured frame's sound mixed), it prints, names and paths URI-encoded, then "@@mix done" and quits:
#   @@mix window <ms>
#   @@mix bus <name>|<volume dB at the end, or "gone">|<send>|<effects>|<receives sends: 1 or 0>|<dB in the mix per window>|<own fader dB per window>|<its send falls back to Master: 1 or 0>|<the same per window>
#   @@mix player <node path>|<class>|<bus>|<stream class>|<stream path>|<files under it, comma-separated>
#   @@mix scene <path, or node name, empty for none>|<asked for: 1 or 0>|<its root is a Control: 1 or 0>|<frames>    in the order they came
#   @@mix done
# Not in _finalize: Godot calls it only after every node has left the tree, and a game whose shutdown blocks (a thread joined
# in _exit_tree) never gets there; the kit stops such a Godot a short grace after "@@mix done" and keeps the mix (#471).
# Windows follow game time: Movie Maker mixes the sound frame by frame.
extends SceneTree

var _captures := {}         # bus name -> AudioEffectCapture
var _power := {}            # bus name -> Array of float (power in the mix, summed per window)
var _counts := {}           # bus name -> Array of int (samples per window)
var _faders := {}           # bus name -> Array of float (own fader dB, summed per window)
var _fell := {}             # bus name -> Array of int (1 where its send fell back to Master at the end of the window)
var _frames := {}           # bus name -> Array of int (frames per window, for the fader mean)
var _window_frames := 6
var _window_ms := 100
var _frame := 0
var _total := -1             # frames to measure (HYPERDOT_MIX_FRAMES); -1: until Godot quits, reported in _finalize
var _reported := false
var _players := {}
var _asked := ""
var _stage: RefCounted
var _scenes := {}            # scene file (or node name, "" for none) -> [root is a Control, frames]


func _initialize() -> void:
	var scene_path := OS.get_environment("HYPERDOT_MIX_SCENE")
	if scene_path == "":
		scene_path = str(ProjectSettings.get_setting("application/run/main_scene", ""))
	var ms := OS.get_environment("HYPERDOT_MIX_WINDOW_MS")
	if ms.is_valid_int():
		_window_ms = maxi(17, int(ms))
	_window_frames = maxi(1, int(round(_window_ms * 60.0 / 1000.0)))
	_window_ms = int(round(_window_frames * 1000.0 / 60.0))
	var total := OS.get_environment("HYPERDOT_MIX_FRAMES")
	if total.is_valid_int() and int(total) > 0:
		_total = int(total)
	_attach()
	if scene_path == "":
		printerr("@@mix error no scene: the project has no main scene and none was given")
		_reported = true
		print("@@mix done")
		quit(1)
		return
	var packed := load(scene_path) as PackedScene
	if packed == null:
		printerr("@@mix error cannot load %s as a scene" % scene_path)
		_reported = true
		print("@@mix done")
		quit(1)
		return
	_asked = packed.resource_path
	change_scene_to_packed(packed)


# A capture at the end of every bus that has none of ours.
func _attach() -> void:
	for bus in AudioServer.bus_count:
		var name := AudioServer.get_bus_name(bus)
		var capture: AudioEffectCapture = _captures.get(name)
		var present := false
		if capture != null:
			for e in AudioServer.get_bus_effect_count(bus):
				if AudioServer.get_bus_effect(bus, e) == capture:
					present = true
		if not present:
			capture = AudioEffectCapture.new()
			capture.buffer_length = 0.5
			AudioServer.add_bus_effect(bus, capture)
			_captures[name] = capture
		if not _power.has(name):
			_power[name] = []
			_counts[name] = []
			_faders[name] = []
			_fell[name] = []
			_frames[name] = []


# The bus a bus's sound goes to. Godot mixes a send only into a bus before it in the list; one to a later bus, to itself or to
# a name no bus has goes to Master instead ("Invalid, send to master" in servers/audio/audio_server.cpp).
func _target_of(bus: int) -> int:
	var target := AudioServer.get_bus_index(AudioServer.get_bus_send(bus))
	return 0 if target < 0 or target >= bus else target


func _falls_back(bus: int) -> bool:
	var send := str(AudioServer.get_bus_send(bus))
	return bus > 0 and send != "" and AudioServer.get_bus_name(_target_of(bus)) != send


# The gain from a bus's capture to the speakers now: its fader and every one on its way to Master, 0 when one is muted.
func _gain_to_master(bus: int) -> float:
	var gain := 1.0
	while true:
		if AudioServer.is_bus_mute(bus):
			return 0.0
		gain *= db_to_linear(AudioServer.get_bus_volume_db(bus))
		if bus == 0:
			break
		bus = _target_of(bus)
	return gain


func _drain(window: int) -> void:
	for bus in AudioServer.bus_count:
		var name := AudioServer.get_bus_name(bus)
		var capture: AudioEffectCapture = _captures.get(name)
		if capture == null:
			continue
		var available := capture.get_frames_available()
		var sum := 0.0
		if available > 0:
			for sample in capture.get_buffer(available):
				sum += (sample.x * sample.x + sample.y * sample.y) * 0.5
		var gain := _gain_to_master(bus)
		var power: Array = _power[name]
		var counts: Array = _counts[name]
		var faders: Array = _faders[name]
		var fell: Array = _fell[name]
		var frames: Array = _frames[name]
		while power.size() <= window:
			power.append(0.0)
			counts.append(0)
			faders.append(0.0)
			fell.append(0)
			frames.append(0)
		power[window] += sum * gain * gain
		counts[window] += available
		faders[window] += AudioServer.get_bus_volume_db(bus)
		fell[window] = 1 if _falls_back(bus) else 0
		frames[window] += 1


func _process(_delta: float) -> bool:
	if _reported:
		return false
	if _total >= 0 and _frame >= _total:
		_report()
		quit(0)
		return false
	_attach()
	@warning_ignore("integer_division")
	_drain(_frame / _window_frames)
	_note_scene()
	_frame += 1
	if _frame % 3 == 0:
		_note_players(root)
	return false


# Which scene played (#472, stage.gd): the main scene is often a menu, and a scene can send the game to another one.
func _note_scene() -> void:
	if _stage == null:
		_stage = load((get_script() as Script).resource_path.get_base_dir().path_join("stage.gd")).new()
		_stage.start(self, null, _asked)
	var key: String = _stage.look()
	if key == "" and not _stage.gone:
		return  # the first one is not in yet
	if not _scenes.has(key):
		_scenes[key] = [_stage.ui, 0]
	_scenes[key][1] += 1


func _note_players(node: Node) -> void:
	for child in node.get_children():
		if (child is AudioStreamPlayer and (child as AudioStreamPlayer).playing) \
				or (child is AudioStreamPlayer2D and (child as AudioStreamPlayer2D).playing) \
				or (child is AudioStreamPlayer3D and (child as AudioStreamPlayer3D).playing):
			var stream: AudioStream = child.get("stream")
			var bus := str(child.get("bus"))
			var path := str(root.get_path_to(child))
			var key := "%s|%s" % [path, bus]
			if not _players.has(key):
				var files := PackedStringArray()
				for f in _files_of(stream, 0):
					files.append(f.uri_encode())
				_players[key] = "%s|%s|%s|%s|%s|%s" % [path.uri_encode(), child.get_class(), bus.uri_encode(),
					stream.get_class() if stream else "", (stream.resource_path if stream else "").uri_encode(), ",".join(files)]
		_note_players(child)


# The sound files under a stream: its own file, or those of the streams a randomizer, playlist, synchronized or
# interactive stream holds.
func _files_of(stream: AudioStream, depth: int) -> PackedStringArray:
	var files := PackedStringArray()
	if stream == null or depth > 4:
		return files
	var path := stream.resource_path
	if path != "" and not path.contains("::") and (path.ends_with(".wav") or path.ends_with(".ogg") or path.ends_with(".mp3")):
		files.append(path)
		return files
	var inner: Array[AudioStream] = []
	if stream is AudioStreamRandomizer:
		for i in (stream as AudioStreamRandomizer).streams_count:
			inner.append((stream as AudioStreamRandomizer).get_stream(i))
	elif stream is AudioStreamPlaylist:
		for i in (stream as AudioStreamPlaylist).stream_count:
			inner.append((stream as AudioStreamPlaylist).get_list_stream(i))
	elif stream is AudioStreamSynchronized:
		for i in (stream as AudioStreamSynchronized).stream_count:
			inner.append((stream as AudioStreamSynchronized).get_sync_stream(i))
	elif stream is AudioStreamInteractive:
		for i in (stream as AudioStreamInteractive).clip_count:
			inner.append((stream as AudioStreamInteractive).get_clip_stream(i))
	for s in inner:
		for f in _files_of(s, depth + 1):
			if not files.has(f):
				files.append(f)
	return files


func _finalize() -> void:
	if not _reported:
		_report()


func _report() -> void:
	_reported = true
	# What the last frame mixed.
	@warning_ignore("integer_division")
	_drain(maxi(0, _frame - 1) / _window_frames)
	var receivers := {}
	for bus in AudioServer.bus_count:
		if bus > 0:
			receivers[AudioServer.get_bus_name(_target_of(bus))] = true
	print("@@mix window %d" % _window_ms)
	for key in _scenes:
		print("@@mix scene %s|%d|%d|%d" % [str(key).uri_encode(), 1 if key == _asked else 0, 1 if _scenes[key][0] else 0, _scenes[key][1]])
	for name in _power:
		var bus := AudioServer.get_bus_index(name)
		var levels := PackedStringArray()
		var faders := PackedStringArray()
		var power: Array = _power[name]
		for w in power.size():
			var n: int = _counts[name][w]
			var p: float = power[w]
			levels.append("-inf" if n == 0 or p <= 0.0 else "%.2f" % (10.0 * log(p / n) / log(10.0)))
			var f: int = _frames[name][w]
			faders.append("%.2f" % (_faders[name][w] / f) if f > 0 else "")
		var effects := PackedStringArray()
		var volume := "gone"
		var send := ""
		var falls_back := false
		if bus >= 0:
			volume = "%.2f" % AudioServer.get_bus_volume_db(bus)
			send = str(AudioServer.get_bus_send(bus)) if bus > 0 else ""
			falls_back = _falls_back(bus)
			for e in AudioServer.get_bus_effect_count(bus):
				var effect := AudioServer.get_bus_effect(bus, e)
				if not (effect is AudioEffectCapture) and AudioServer.is_bus_effect_enabled(bus, e):
					effects.append(effect.get_class())
		print("@@mix bus %s|%s|%s|%s|%d|%s|%s|%d|%s" % [str(name).uri_encode(), volume, send.uri_encode(), " ".join(effects),
			1 if receivers.has(name) else 0, ",".join(levels), ",".join(faders), 1 if falls_back else 0, ",".join(PackedStringArray(_fell[name].map(str)))])
	for key in _players:
		print("@@mix player %s" % _players[key])
	print("@@mix done")
