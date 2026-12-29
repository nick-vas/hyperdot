## Plays effects through Sound Manager without losing any: an autoload named Sfx, listed after SoundManager.
## Sound Manager starts a sound at the end of the frame, and takes back a player that has not started yet when it needs
## one more, so past its 8 free players a frame's sounds replace each other. Here a new player is added first instead.
extends Node

const COOLDOWN_MSEC := 50  ## The same sound again within this time is skipped (game-audio, section 3).
const MAX_VOICES := 32     ## Sounds at once, over all kinds.

var _last := {}


func _ready() -> void:
	# The kit's five buses (game-audio, section 1). Sound Manager finds Music, SFX and UI by itself, never Ambience.
	if AudioServer.get_bus_index(&"Ambience") > -1:
		SoundManager.set_default_ambient_sound_bus("Ambience")


## The player that will play it, or null when it was skipped.
func play(sound: AudioStream, bus := "") -> AudioStreamPlayer:
	var now := Time.get_ticks_msec()
	if now - int(_last.get(sound, -COOLDOWN_MSEC)) < COOLDOWN_MSEC:
		return null
	var pool: Node = SoundManager.sound_effects
	if pool.busy_players.size() >= MAX_VOICES:
		return null
	_last[sound] = now
	if pool.available_players.is_empty():
		var player := AudioStreamPlayer.new()
		pool.add_child(player)
		player.finished.connect(pool.mark_player_as_available.bind(player))
		pool.available_players.append(player)
	return SoundManager.play_sound(sound, bus)
