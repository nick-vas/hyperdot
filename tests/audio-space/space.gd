extends SceneTree
# Measures what game-audio's space.md quotes (#417): AudioStreamPlayer3D's attenuation models, max_distance and max_db, the
# centre pan and panning_strength, the distance filter, a low-pass bus for occlusion, Doppler, and an Area3D's reverb bus.
# Run by tests/Test-AudioSpace.ps1 with a display, OpenGL and Movie Maker, which mixes the sound frame by frame (the same
# samples every run):
#   godot --path <dir> --rendering-driver opengl3 --resolution 64x64 --write-movie <file.avi> --fixed-fps 60 -s res://space.gd
# Levels are dB against the test tone played straight (a sine at 0.488 of full scale, -9.24 dBFS), per channel.
# Prints one line, "SPACE <json>".

const RATE := 44100
const AMPLITUDE := 16000.0

var capture: AudioEffectCapture
var camera: Camera3D
var reference := 0.0
var report := {}


func _initialize() -> void:
	capture = AudioEffectCapture.new()
	# Its default 0.1 s buffer drops what a longer window brings.
	capture.buffer_length = 4.0
	AudioServer.add_bus_effect(0, capture)
	_run.call_deferred()


func _sine(freq: float) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(RATE * 2)
	for i in RATE:
		data.encode_s16(i * 2, int(sin(TAU * freq * i / RATE) * AMPLITUDE))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.data = data
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_end = RATE
	return stream


func _db(power: float) -> float:
	return 10.0 * log(maxf(power, 1e-20)) / log(10.0)


# Waits settle frames, then measures frames frames of a bus's capture: left and right dB against the reference, and the
# frequency from the left channel's zero crossings.
func _measure(frames := 12, settle := 6, on: AudioEffectCapture = null) -> Dictionary:
	var source := capture if on == null else on
	for i in settle:
		await process_frame
	source.clear_buffer()
	for i in frames:
		await process_frame
	var buffer := source.get_buffer(source.get_frames_available())
	var left := 0.0
	var right := 0.0
	var crossings := 0
	for i in buffer.size():
		left += buffer[i].x * buffer[i].x
		right += buffer[i].y * buffer[i].y
		if i > 0 and (buffer[i - 1].x < 0.0) != (buffer[i].x < 0.0):
			crossings += 1
	var n := maxf(1.0, buffer.size())
	return {"left": _db(left / n) - reference, "right": _db(right / n) - reference,
		"hz": crossings / 2.0 / (n / AudioServer.get_mix_rate()), "samples": buffer.size()}


func _player(freq := 440.0) -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.stream = _sine(freq)
	root.add_child(player)
	player.play()
	return player


func _round(v: float) -> float:
	return snappedf(v, 0.01)


func _run() -> void:
	reference = _db(pow(AMPLITUDE / 32768.0, 2.0) / 2.0)
	camera = Camera3D.new()
	root.add_child(camera)
	report["mix_rate"] = AudioServer.get_mix_rate()
	report["names"] = _names()
	report["plain"] = await _plain()
	report["attenuation"] = await _attenuation()
	report["max_distance"] = await _max_distance()
	report["defaults"] = await _defaults()
	report["panning"] = await _panning()
	report["filter"] = await _filter()
	report["occlusion"] = await _occlusion()
	report["doppler"] = await _doppler()
	report["reverb"] = await _reverb()
	print("SPACE " + JSON.stringify(report))
	quit()


# The names space.md uses exist, and the defaults it relies on.
func _names() -> Dictionary:
	var missing := []
	var properties := {"AudioStreamPlayer3D": ["area_mask", "doppler_tracking", "unit_size", "max_db", "max_distance", "panning_strength", "attenuation_filter_cutoff_hz", "attenuation_filter_db", "attenuation_model"],
		"Camera3D": ["doppler_tracking"], "Area3D": ["reverb_bus_enabled", "reverb_bus_name", "reverb_bus_amount", "reverb_bus_uniformity", "audio_bus_override", "audio_bus_name"],
		"AudioEffectReverb": ["dry", "wet", "room_size", "damping"], "AudioEffectLowPassFilter": ["cutoff_hz"], "AudioStreamGenerator": ["buffer_length"],
		"CollisionObject3D": ["collision_layer"], "StaticBody3D": ["physics_material_override"], "GridMap": ["mesh_library"]}
	for cls in properties:
		var have: Array = ClassDB.class_get_property_list(cls).map(func(p: Dictionary) -> String: return p.name)
		for property in properties[cls]:
			if not property in have:
				missing.append(cls + "." + property)
	for method in ["push_frame", "push_buffer", "get_frames_available"]:
		if not ClassDB.class_has_method("AudioStreamGeneratorPlayback", method):
			missing.append("AudioStreamGeneratorPlayback." + method)
	if not ClassDB.class_exists("AudioStreamRandomizer"):
		missing.append("AudioStreamRandomizer")
	if not ProjectSettings.has_setting("audio/general/3d_panning_strength"):
		missing.append("audio/general/3d_panning_strength")
	var player := AudioStreamPlayer3D.new()
	var reverb := AudioEffectReverb.new()
	var out := {"missing": missing, "doppler_player": player.doppler_tracking, "doppler_camera": camera.doppler_tracking, "reverb_dry": reverb.dry}
	player.free()
	return out


# The tone on an AudioStreamPlayer: 0 dB, both channels.
func _plain() -> Dictionary:
	var player := AudioStreamPlayer.new()
	player.stream = _sine(440.0)
	root.add_child(player)
	player.play()
	var m := await _measure()
	player.free()
	return {"left": _round(m.left), "right": _round(m.right), "hz": m.hz}


# Each model with unit_size 1, in front of the camera at 1 to 16 m: the left channel's dB.
func _attenuation() -> Dictionary:
	var out := {}
	var models := {"inverse": AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE, "inverse_square": AudioStreamPlayer3D.ATTENUATION_INVERSE_SQUARE_DISTANCE,
		"logarithmic": AudioStreamPlayer3D.ATTENUATION_LOGARITHMIC, "disabled": AudioStreamPlayer3D.ATTENUATION_DISABLED}
	for model in models:
		var player := _player()
		player.attenuation_model = models[model]
		player.unit_size = 1.0
		player.attenuation_filter_db = 0.0
		var levels := []
		for d in [1.0, 2.0, 4.0, 8.0, 16.0]:
			player.position = Vector3(0.0, 0.0, -d)
			levels.append(_round((await _measure()).left))
		out[model] = levels
		player.free()
	return out


# Inverse distance, unit_size 1, with max_distance 20 against none: the left channel at 5, 10, 15, 19 and 21 m.
func _max_distance() -> Dictionary:
	var out := {}
	for limit in [0.0, 20.0]:
		var player := _player()
		player.unit_size = 1.0
		player.max_distance = limit
		player.attenuation_filter_db = 0.0
		var levels := []
		for d in [5.0, 10.0, 15.0, 19.0, 21.0]:
			player.position = Vector3(0.0, 0.0, -d)
			levels.append(_round((await _measure()).left))
		out["none" if limit == 0.0 else "20"] = levels
		player.free()
	return out


# Godot's defaults: unit_size 10 and max_db 3. Inside about 7 m the level stops rising (max_db); a centred source is 3 dB
# under the plain tone in each channel (the pan law), so 0 dB with max_db's 3.
func _defaults() -> Dictionary:
	var player := _player()
	player.attenuation_filter_db = 0.0
	var out := {"unit_size": player.unit_size, "max_db": player.max_db, "panning_strength": player.panning_strength,
		"project_panning_strength": ProjectSettings.get_setting("audio/general/3d_panning_strength"),
		"attenuation_filter_cutoff_hz": player.attenuation_filter_cutoff_hz, "max_distance": player.max_distance}
	var levels := []
	for d in [1.0, 4.0, 8.0, 20.0, 40.0]:
		player.position = Vector3(0.0, 0.0, -d)
		levels.append(_round((await _measure()).left))
	out["levels_1_4_8_20_40"] = levels
	player.max_db = 0.0
	player.position = Vector3(0.0, 0.0, -1.0)
	out["max_db_0_at_1"] = _round((await _measure()).left)
	player.free()
	return out


# A source 2 m to the right, unit_size 2 (so 0 dB before panning): left and right at panning_strength 0, 1 and 2.
func _panning() -> Dictionary:
	var out := {}
	var player := _player()
	player.unit_size = 2.0
	player.attenuation_filter_db = 0.0
	player.position = Vector3(2.0, 0.0, 0.0)
	for strength in [0.0, 1.0, 2.0]:
		player.panning_strength = strength
		var m := await _measure()
		out[str(strength)] = [_round(m.left), _round(m.right)]
	player.free()
	return out


# The distance filter (a high shelf from attenuation_filter_cutoff_hz, down to attenuation_filter_db): a 200 Hz and a 6 kHz
# tone at 10, 40 and 160 m, unit_size 10, against the same tones with the filter off.
func _filter() -> Dictionary:
	var out := {}
	for freq in [200.0, 6000.0]:
		var player := _player(freq)
		var drops := []
		for d in [10.0, 40.0, 160.0]:
			player.position = Vector3(0.0, 0.0, -d)
			player.attenuation_filter_db = -24.0
			var filtered: float = (await _measure()).left
			player.attenuation_filter_db = 0.0
			var plain: float = (await _measure()).left
			drops.append(_round(filtered - plain))
		out[str(int(freq))] = drops
		player.free()
	return out


# Occlusion through a bus: "Occluded" with AudioEffectLowPassFilter at 800 Hz, sent to Master. A 200 Hz and a 4 kHz tone
# routed there against the same on Master.
func _occlusion() -> Dictionary:
	AudioServer.add_bus()
	var bus := AudioServer.bus_count - 1
	AudioServer.set_bus_name(bus, "Occluded")
	AudioServer.set_bus_send(bus, "Master")
	var lowpass := AudioEffectLowPassFilter.new()
	lowpass.cutoff_hz = 800.0
	AudioServer.add_bus_effect(bus, lowpass)
	var out := {"cutoff_hz": lowpass.cutoff_hz, "db": lowpass.db}
	for freq in [200.0, 4000.0]:
		var player := AudioStreamPlayer.new()
		player.stream = _sine(freq)
		root.add_child(player)
		player.play()
		var open: float = (await _measure()).left
		player.bus = &"Occluded"
		var shut: float = (await _measure()).left
		out[str(int(freq))] = _round(shut - open)
		player.free()
	return out


# Doppler at 34.3 m/s (a tenth of the speed of sound) straight towards the camera and away, the source moved in
# _physics_process: with doppler_tracking PHYSICS_STEP on the player and the camera, on the player only, on the camera only, and off.
func _doppler() -> Dictionary:
	var out := {}
	for tracking in ["physics", "player", "camera", "off"]:
		for direction in ["towards", "away"]:
			var mover := Mover.new()
			mover.velocity = Vector3(0.0, 0.0, 34.3 if direction == "towards" else -34.3)
			mover.position = Vector3(0.0, 0.0, -120.0 if direction == "towards" else -30.0)
			var player := AudioStreamPlayer3D.new()
			player.stream = _sine(440.0)
			player.unit_size = 100.0
			player.attenuation_filter_db = 0.0
			var mode := AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP if tracking in ["physics", "player"] else AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
			player.doppler_tracking = mode
			camera.doppler_tracking = Camera3D.DOPPLER_TRACKING_PHYSICS_STEP if tracking in ["physics", "camera"] else Camera3D.DOPPLER_TRACKING_DISABLED
			mover.add_child(player)
			root.add_child(mover)
			player.play()
			var m := await _measure(90, 40)
			out["%s_%s" % [tracking, direction]] = snappedf(m.hz, 0.1)
			mover.free()
	camera.doppler_tracking = Camera3D.DOPPLER_TRACKING_DISABLED
	return out


# An Area3D around the camera with reverb_bus_enabled, and a player inside it and outside, with area_mask at its default (0)
# and 1. The Room bus has its own capture (no reverb effect: what arrives is the send), and sends to Master.
func _reverb() -> Dictionary:
	AudioServer.add_bus()
	var bus := AudioServer.bus_count - 1
	AudioServer.set_bus_name(bus, "Room")
	AudioServer.set_bus_send(bus, "Master")
	var room := AudioEffectCapture.new()
	room.buffer_length = 4.0
	AudioServer.add_bus_effect(bus, room)
	var area := Area3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(20.0, 20.0, 20.0)
	shape.shape = box
	area.add_child(shape)
	area.reverb_bus_enabled = true
	area.reverb_bus_name = &"Room"
	area.reverb_bus_amount = 0.5
	root.add_child(area)
	var player := _player()
	player.unit_size = 10.0
	player.attenuation_filter_db = 0.0
	var out := {"amount": area.reverb_bus_amount, "uniformity": area.reverb_bus_uniformity, "area_mask_default": player.area_mask}
	for mask in [0, 1]:
		player.area_mask = mask
		for place in ["inside", "outside"]:
			player.position = Vector3(0.0, 0.0, -5.0 if place == "inside" else -30.0)
			var direct := await _measure()
			var sent := await _measure(12, 0, room)
			out["mask%d_%s" % [mask, place]] = {"master": _round(direct.left), "room": _round(sent.left)}
	player.free()
	area.free()
	return out


class Mover:
	extends Node3D
	var velocity := Vector3.ZERO

	func _physics_process(delta: float) -> void:
		position += velocity * delta
