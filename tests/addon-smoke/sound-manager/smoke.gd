extends "res://smoke_base.gd"


func run() -> void:
	var sounds: Node = get_node("/root/SoundManager")
	for asked: int in [8, 12]:
		var streams := _tones(asked)
		for stream in streams:
			sounds.play_sound(stream)
		await frames(2)
		var heard := _heard(streams)
		if asked == 8:
			check(heard == 8, "8 sounds in one frame all play (%d)" % heard)
		else:
			fault(heard < asked, "more-than-8-sounds-in-a-frame")
		await get_tree().create_timer(1.3).timeout
	var sfx: Node = load("res://joins/sfx.gd").new()
	add_child(sfx)
	var many := _tones(30)
	for stream in many:
		sfx.play(stream)
	await frames(2)
	check(_heard(many) == 30, "with sfx.gd 30 sounds in one frame all play (%d)" % _heard(many))
	var more := _tones(10)
	for stream in more:
		sfx.play(stream)
	await frames(2)
	check(_heard(many + more) == 32, "32 at once are the most (%d)" % _heard(many + more))
	await get_tree().create_timer(1.3).timeout
	var same := _tones(1)[0]
	check(sfx.play(same) != null and sfx.play(same) == null, "the same sound twice in a frame is one sound")
	await get_tree().create_timer(1.3).timeout
	check(sounds.sound_effects.busy_players.is_empty() and sounds.sound_effects.available_players.size() <= 8, "the pool shrinks again")


func _tones(count: int) -> Array[AudioStreamWAV]:
	var out: Array[AudioStreamWAV] = []
	for i in count:
		var stream := AudioStreamWAV.new()
		stream.mix_rate = 44100
		var silence := PackedByteArray()
		silence.resize(44100)
		stream.data = silence
		out.append(stream)
	return out


func _heard(streams: Array[AudioStreamWAV]) -> int:
	var playing := {}
	for player: AudioStreamPlayer in get_node("/root/SoundManager").find_children("*", "AudioStreamPlayer", true, false):
		if player.playing:
			playing[player.stream] = true
	return streams.filter(func(stream: AudioStreamWAV) -> bool: return playing.has(stream)).size()
