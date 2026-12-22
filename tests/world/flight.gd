extends Node3D
# The flight bench recipe of the world skill (#418): a camera flying at SPEED along +x over the heavy chunks of
# make_chunks.gd, streamed around it by chunk_streamer.gd. Run by tests/Test-World.ps1 as
#   hyperdot.ps1 bench -Scene res://flight.tscn -Sweep streaming=threaded,sync -Expect monitor:world/streaming=sweep
# so the game gets --streaming=threaded or --streaming=sync: loaded on a thread, or on the main thread at each border. The
# monitor world/streaming reads the mode's place in that list (0 threaded, 1 sync), so a run that ignored the flag fails.

const SPEED := 40.0

var camera := Camera3D.new()


func _ready() -> void:
	var threaded := true
	for arg in OS.get_cmdline_user_args():
		if arg == "--streaming=sync":
			threaded = false
	camera.position = Vector3(16.0, 20.0, 16.0)
	camera.rotation_degrees = Vector3(-30.0, -90.0, 0.0)
	add_child(camera)
	camera.make_current()
	var streamer: ChunkStreamer = load("res://chunk_streamer.gd").new()
	streamer.target = camera
	streamer.chunk_size = 32.0
	streamer.chunk_path = "res://heavy/chunk_%d_%d.tscn"
	streamer.load_radius = 1
	streamer.unload_radius = 2
	streamer.threaded = threaded
	add_child(streamer)
	Performance.add_custom_monitor(&"world/streaming", func() -> int: return 0 if streamer.threaded else 1)


func _process(delta: float) -> void:
	camera.position.x += SPEED * delta
