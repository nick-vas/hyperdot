## An ambient soundscape (#417): beds that loop under everything, and one-shots (a bird, a creak, a distant dog) at random
## times and places around the listener, so the place never sounds like a loop. Soundscape.cs is the C# twin.
## .agents/skills/game-audio/space.md.
##
## Beds start at random points in their streams, so two layers of one length never line up the same way twice; each
## must loop (the import's Loop, or AudioStreamWAV.loop_mode). One-shots take the oldest of `voices` players, so they
## never stack more than that, and a hitch (a level load) plays one, not the ones it skipped.
class_name Soundscape
extends Node3D

signal played(stream: AudioStream, at: Vector3)

## Looping beds (wind, a room tone, rain), non-positional.
@export var beds: Array[AudioStream] = []
## One-shots placed around the listener.
@export var one_shots: Array[AudioStream] = []
## Set it to the game's ambience or SFX bus, so the volume settings reach it.
@export var bus := &"Master"
## Seconds between one-shots.
@export var interval_min := 4.0
@export var interval_max := 12.0
## Metres from the listener on the ground plane, and above the listener.
@export var distance_min := 5.0
@export var distance_max := 20.0
@export var height_min := 0.0
@export var height_max := 6.0
## How many one-shots can sound at once.
@export var voices := 4
## 0 for a different soundscape each run; any other number repeats it (tests, replays).
@export var random_seed := 0

var rng := RandomNumberGenerator.new()
var bed_players: Array[AudioStreamPlayer] = []
var _voices: Array[AudioStreamPlayer3D] = []
var _next_voice := 0
var _wait := 0.0


func _ready() -> void:
	if random_seed != 0:
		rng.seed = random_seed
	else:
		rng.randomize()
	for stream in beds:
		if stream == null:
			continue
		var bed := AudioStreamPlayer.new()
		bed.stream = stream
		bed.bus = bus
		add_child(bed)
		bed.play(rng.randf() * stream.get_length())
		bed_players.append(bed)
	for i in voices:
		var voice := AudioStreamPlayer3D.new()
		voice.bus = bus
		add_child(voice)
		_voices.append(voice)
	_wait = rng.randf_range(interval_min, interval_max)


func _process(delta: float) -> void:
	if one_shots.is_empty() or _voices.is_empty():
		return
	_wait -= delta
	if _wait > 0.0:
		return
	# From now, not from when it was due: after a hitch (a level load) one one-shot plays, not a burst.
	_wait = maxf(_wait, 0.0) + rng.randf_range(interval_min, interval_max)
	var stream := one_shots[rng.randi_range(0, one_shots.size() - 1)]
	var angle := rng.randf() * TAU
	var distance := rng.randf_range(distance_min, distance_max)
	var at := _centre() + Vector3(cos(angle) * distance, rng.randf_range(height_min, height_max), sin(angle) * distance)
	var voice := _voices[_next_voice]
	_next_voice = (_next_voice + 1) % _voices.size()
	voice.global_position = at
	voice.stream = stream
	voice.play()
	played.emit(stream, at)


## The listener's position: the AudioListener3D's, else the current camera's, else this node's.
func _centre() -> Vector3:
	var listener := get_viewport().get_audio_listener_3d()
	if listener != null:
		return listener.global_position
	var camera := get_viewport().get_camera_3d()
	return camera.global_position if camera != null else global_position
