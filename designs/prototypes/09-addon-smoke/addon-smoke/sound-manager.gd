extends Node
func _ready() -> void:
	var sounds := get_node("/root/SoundManager")
	await get_tree().process_frame
	for asked in [8, 12]:
		var streams: Array[AudioStreamWAV] = []
		for i in asked:
			var stream := AudioStreamWAV.new()
			stream.mix_rate = 44100
			stream.data.resize(1)
			var silence := PackedByteArray()
			silence.resize(88200)
			stream.data = silence
			streams.append(stream)
			sounds.play_sound(stream)
		await get_tree().process_frame
		await get_tree().process_frame
		var playing := {}
		for player in sounds.find_children("*", "AudioStreamPlayer", true, false):
			if player.playing:
				playing[player.stream] = true
		var heard := streams.filter(func(s: AudioStream) -> bool: return playing.has(s)).size()
		if heard == asked: print("[smoke] ok %d sounds in one frame all play" % asked)
		elif asked > 8: print("[smoke] fault more-than-8-sounds-in-a-frame")
		else: print("[smoke] fail %d of %d sounds play" % [heard, asked])
		await get_tree().create_timer(1.5).timeout
	print("[smoke] done")
	get_tree().quit()
