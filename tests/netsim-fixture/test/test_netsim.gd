# The netsim harness (ci/godot/templates/netsim) on a small game: the host spawns crates and moves them, each client
# owns a player and moves it, everything through MultiplayerSpawner and MultiplayerSynchronizer, and clients broadcast
# reliable RPCs through the host. tests/Test-NetSim.ps1 copies the harness into test/ and runs this with GUT.
extends GutTest

var sim: NetSim
## What the last round_sent_to_observer left in the harness's problems.
var round_problems: PackedStringArray = []
## Per peer id, the "blip" RPCs its World received.
var blips := {}


func after_each() -> void:
	if sim != null:
		sim.dispose()
		sim = null
	blips.clear()


# --- The game ---------------------------------------------------------------------------------------------------------

func build_world(branch: Node) -> void:
	var world := World.new()
	world.name = "World"
	world.test = self
	branch.add_child(world)
	var spawner := MultiplayerSpawner.new()
	spawner.name = "Spawner"
	spawner.spawn_path = NodePath("../World")
	spawner.spawn_function = make_thing
	branch.add_child(spawner)


## data: ["crate", n] (the host's) or ["player", peer id] (owned by that peer).
func make_thing(data: Array) -> Node:
	var node := Node2D.new()
	var player: bool = data[0] == "player"
	node.name = ("Player%d" if player else "Crate%d") % int(data[1])
	var sync := MultiplayerSynchronizer.new()
	sync.name = "Sync"
	var config := SceneReplicationConfig.new()
	config.add_property(NodePath(".:position"))
	config.property_set_replication_mode(NodePath(".:position"), SceneReplicationConfig.REPLICATION_MODE_ALWAYS)
	config.add_property(NodePath(".:rotation"))
	config.property_set_spawn(NodePath(".:rotation"), true)
	config.property_set_replication_mode(NodePath(".:rotation"), SceneReplicationConfig.REPLICATION_MODE_ON_CHANGE)
	sync.replication_config = config
	sync.root_path = NodePath("..")
	node.add_child(sync)
	if player:
		node.set_multiplayer_authority(int(data[1]), true)
	return node


class World extends Node2D:
	var test: Object

	@rpc("any_peer", "reliable")
	func hit(seq: int) -> void:
		test.sim.rpc_ran(self, &"hit", seq)

	@rpc("authority", "reliable")
	func hand(_seat: int, _vote: int) -> void:
		pass

	@rpc("authority", "reliable")
	func total(_sum: int) -> void:
		pass

	@rpc("authority", "unreliable")
	func note(_n: int) -> void:
		pass

	@rpc("authority", "unreliable")
	func blip(seq: int) -> void:
		test.blips[multiplayer.get_unique_id()] = seq


func world(peer: NetSimPeer) -> Node:
	return peer.branch.get_node("World")


func spawner(peer: NetSimPeer) -> MultiplayerSpawner:
	return peer.branch.get_node("Spawner")


## A round of a card game on the host: peers 2 and 3 hold a hidden vote each, everyone sees only the total, peer 4 watches.
## game: "correct", "reveal" (the hands are shown to everyone at frame REVEAL), "broadcast" (the bug: hands go to everyone
## and the HUD hides them), "timing" (the bug: a message goes out only when one vote is higher), "chatty" (correct, but
## the bigger vote's owner gets more private messages). Returns what the observer was sent, up to before_frame.
const REVEAL := 60

func round_sent_to_observer(game: String, votes: Array, before_frame := -1, settings := {}) -> PackedStringArray:
	sim = NetSim.new(get_tree(), {"seed": 21, "latency": 0.03}.merged(settings, true))
	sim.add_host(build_world)
	for i in 3:
		await sim.join(build_world)
	var table := world(sim.host)
	var start := sim.frame
	await sim.step(90, func(frame: int) -> void:
		var at := frame - start
		if at == 10:
			for i in 2:
				if game == "broadcast":
					table.hand.rpc(i, votes[i])
				else:
					table.hand.rpc_id(2 + i, i, votes[i])
		if at == 20 and game == "timing" and votes[0] > votes[1]:
			table.blip.rpc(0)
		if at == 25 and game == "chatty":
			for i in 2:
				for n: int in votes[i]:
					table.note.rpc_id(2 + i, n)
		if at == 40:
			table.total.rpc(votes[0] + votes[1])
		if at == REVEAL and game == "reveal":
			for i in 2:
				table.hand.rpc(i, votes[i])
		if at > 40 and at % 5 == 0:
			table.blip.rpc(at))
	var sent := sim.sent_to(sim.peers[4], start + before_frame if before_frame >= 0 else -1)
	round_problems = sim.problems
	sim.dispose()
	sim = null
	return sent


## The host's crates: one spawned every 20 frames up to frame 200, every crate moving one pixel a frame (by sim.delta,
## not Godot's delta), turning now and then, and the oldest freed every 50 frames.
func crates(frame: int) -> void:
	var host_world := world(sim.host)
	if frame <= 200 and frame % 20 == 0:
		spawner(sim.host).spawn(["crate", frame])
	if frame <= 200 and frame % 50 == 0 and host_world.get_child_count() > 1:
		host_world.get_child(0).queue_free()
	if frame <= 200:
		for crate: Node2D in host_world.get_children():
			if crate.name.begins_with("Crate"):
				crate.position.x += 60.0 * sim.delta
				if frame % 37 == 0:
					crate.rotation += 0.5


## Each client moves its own player on a circle.
func players(frame: int) -> void:
	for id: int in sim.connected_ids():
		if id == 1 or sim.peers[id].is_paused():
			continue
		var player := world(sim.peers[id]).get_node_or_null("Player%d" % id) as Node2D
		if player != null:
			var t := frame * sim.delta + id
			player.position = Vector2(cos(t), sin(t)) * 200.0 + Vector2(id * 1000, 0)


const PROPERTIES := {"position": 0.01, "rotation": 0.0001}


func crate_run(seed_value: int, loss: float) -> NetSim:
	var s := NetSim.new(get_tree(), {"seed": seed_value, "latency": 0.05, "jitter": 0.02, "loss": loss})
	sim = s
	s.add_host(build_world)
	await s.join(build_world)
	await s.join(build_world)
	await s.step(100, crates)
	await s.join(build_world)          # a late joiner, while crates come and go
	await s.step(200, crates)
	await s.step(60)                   # a second to settle
	return s


# --- Scenarios --------------------------------------------------------------------------------------------------------

func test_same_seed_same_traffic() -> void:
	var first := (await crate_run(1, 0.05)).traffic_hash()
	sim.dispose()
	var second := (await crate_run(1, 0.05)).traffic_hash()
	sim.dispose()
	var other := (await crate_run(2, 0.05)).traffic_hash()
	assert_eq(second, first, "the same seed gives the same traffic")
	assert_ne(other, first, "another seed gives other traffic")


func test_late_joiner_gets_the_world_as_it_is() -> void:
	await crate_run(1, 0.2)
	assert_eq(sim.problems, PackedStringArray())
	assert_eq(world(sim.peers[4]).get_child_count(), world(sim.host).get_child_count(), "the late joiner has every crate")
	assert_eq(sim.differences(^"World", PROPERTIES), PackedStringArray())


func test_unsynced_property_is_caught() -> void:
	await crate_run(1, 0.05)
	for crate: Node2D in world(sim.host).get_children():
		crate.scale = Vector2(1.5, 1.5)     # scale is not in the replication config
	await sim.step(30)
	var found := sim.differences(^"World", {"scale": 0.0})
	assert_gt(found.size(), 0, "a property the synchronizer does not carry shows as differences")
	assert_string_contains(found[0], "scale")


func test_reliable_broadcast_runs_once_on_every_peer_the_caller_knew() -> void:
	sim = NetSim.new(get_tree(), {"seed": 3, "latency": 0.04, "jitter": 0.03, "loss": 0.05})
	sim.add_host(build_world)
	await sim.join(build_world)
	var third := await sim.join(build_world)
	var seq := [0]
	var broadcast := func(frame: int) -> void:
		if frame % 7 != 0:
			return
		for id: int in sim.connected_ids():
			if id == 1 or sim.peers[id].is_paused():
				continue
			seq[0] += 1
			sim.rpc_called(world(sim.peers[id]), &"hit", seq[0])
			world(sim.peers[id]).hit.rpc(seq[0])   # a client broadcast goes through the host
	await sim.step(60, broadcast)
	sim.outage(third, 2.0)
	await sim.step(60, broadcast)
	sim.add_client(build_world)              # joins while the calls go on
	await sim.step(180, broadcast)
	await sim.step(60)
	assert_gt(seq[0], 60, "enough calls were made: %d" % seq[0])
	assert_eq(sim.rpc_problems(&"hit"), PackedStringArray())


func test_moving_players_never_freeze() -> void:
	sim = NetSim.new(get_tree(), {"seed": 4, "latency": 0.05, "jitter": 0.02, "loss": 0.05})
	sim.add_host(build_world)
	for i in 3:
		var client := await sim.join(build_world)
		spawner(sim.host).spawn(["player", client.id])
	sim.watch_motion(^"World")
	await sim.step(60, players)
	sim.reset_stuck()
	await sim.step(300, players)
	assert_eq(sim.stuck(0.25), PackedStringArray(), "no one sees a moving player stand still for a quarter second")
	# The check notices a freeze: an outage stops one player for everyone else.
	sim.outage(sim.peers[2], 1.0)
	await sim.step(120, players)
	assert_gt(sim.stuck(0.5).size(), 0, "an outage shows as players standing still")


func test_players_that_stop_and_start_are_not_frozen() -> void:
	sim = NetSim.new(get_tree(), {"seed": 11, "latency": 0.05, "jitter": 0.02, "loss": 0.05})
	sim.add_host(build_world)
	for i in 2:
		var client := await sim.join(build_world)
		spawner(sim.host).spawn(["player", client.id])
	sim.watch_motion(^"World")
	var walk_and_wait := func(frame: int) -> void:
		if (frame / 60) % 2 == 0:      # a second walking, a second standing
			players(frame)
	await sim.step(60, players)
	sim.reset_stuck()                      # the spawns have reached everyone
	await sim.step(360, walk_and_wait)
	assert_eq(sim.stuck(0.25), PackedStringArray(), "standing still with its authority is not a freeze")


func test_misspelled_property_is_reported() -> void:
	sim = NetSim.new(get_tree(), {"seed": 12})
	sim.add_host(build_world)
	await sim.join(build_world)
	spawner(sim.host).spawn(["crate", 1])
	await sim.step(10)
	var found := sim.differences(^"World", {"postion": 0.0})
	assert_eq(found, PackedStringArray(["Crate1 has no property 'postion'"]))
	sim.watch_motion(^"World", "postion")
	await sim.step(2)
	assert_eq(sim.problems, PackedStringArray(["watch_motion: Crate1 has no property 'postion'"]))


func test_outage_then_recovery() -> void:
	sim = NetSim.new(get_tree(), {"seed": 5, "latency": 0.05, "loss": 0.05, "timeout": 10.0})
	sim.add_host(build_world)
	var client := await sim.join(build_world)
	await sim.join(build_world)
	await sim.step(60, crates)
	sim.outage(client, 5.0)
	await sim.step(400, crates)
	await sim.step(60)
	assert_eq(sim.connected_ids(), [1, 2, 3], "everyone is still connected after a 5 s outage")
	assert_eq(sim.differences(^"World", PROPERTIES), PackedStringArray())


func test_outage_past_the_timeout_disconnects() -> void:
	sim = NetSim.new(get_tree(), {"seed": 6, "latency": 0.05, "timeout": 5.0})
	sim.add_host(build_world)
	var client := await sim.join(build_world)
	var lost := [false]
	client.api.server_disconnected.connect(func() -> void: lost[0] = true)
	await sim.step(30)
	sim.outage(client, 8.0)
	await sim.run_seconds(6.0)
	assert_true(lost[0], "the client lost the host")
	assert_false(sim.host.api.get_peers().has(client.id), "the host dropped the client")


func test_outages_at_both_ends_add_up_to_a_timeout() -> void:
	sim = NetSim.new(get_tree(), {"seed": 13, "latency": 0.05, "timeout": 5.0})
	sim.add_host(build_world)
	var client := await sim.join(build_world)
	var lost := [false]
	client.api.server_disconnected.connect(func() -> void: lost[0] = true)
	sim.outage(sim.host, 4.0)
	await sim.run_seconds(3.0)
	sim.outage(client, 4.0)               # the link stays silent from 0 to 7 s
	await sim.run_seconds(3.0)
	assert_true(lost[0], "a link silent for longer than the timeout drops, whichever end went quiet")


func test_outage_catches_packets_on_their_way() -> void:
	sim = NetSim.new(get_tree(), {"seed": 14, "latency": 0.1})
	sim.add_host(build_world)
	var client := await sim.join(build_world)
	await sim.step(10)
	world(sim.host).blip.rpc(1)
	sim.outage(client, 1.0)               # the packet left just before the outage
	await sim.run_seconds(2.0)
	assert_false(blips.has(client.id), "an unreliable packet on its way when the link went down is lost")
	world(sim.host).blip.rpc(2)
	await sim.step(10)
	assert_eq(blips.get(client.id), 2, "the link carries packets again after the outage")


func test_stalls_and_a_slow_upload_settle() -> void:
	var hashes := []
	for run in 2:
		sim = NetSim.new(get_tree(), {"seed": 15, "latency": 0.05, "loss": 0.05, "hiccups_per_second": 0.5,
			"hiccup_seconds": 0.3, "upload_bytes_per_second": 20000.0})
		sim.add_host(build_world)
		await sim.join(build_world)
		await sim.join(build_world)
		await sim.step(260, crates)
		await sim.step(90)
		assert_eq(sim.differences(^"World", PROPERTIES), PackedStringArray())
		hashes.append(sim.traffic_hash())
		sim.dispose()
	sim = null
	assert_eq(hashes[1], hashes[0], "stalls and the upload queue come from the seed too")


func test_client_that_leaves_while_joining_never_arrives() -> void:
	sim = NetSim.new(get_tree(), {"seed": 16, "latency": 0.05})
	sim.add_host(build_world)
	var quitter := sim.add_client(build_world)
	sim.leave(quitter)                     # before its connection reached the host
	await sim.step(30)
	assert_eq(Array(sim.host.api.get_peers()), [], "the host never saw it")
	assert_eq(sim.connected_ids(), [1])


func test_client_hitch_under_the_timeout_recovers() -> void:
	sim = NetSim.new(get_tree(), {"seed": 7, "latency": 0.05, "loss": 0.02})
	sim.add_host(build_world)
	var client := await sim.join(build_world)
	await sim.step(60, crates)
	sim.hitch(client, 1.0)
	await sim.step(120, crates)
	await sim.step(60)
	assert_eq(sim.connected_ids(), [1, 2])
	assert_eq(sim.differences(^"World", PROPERTIES), PackedStringArray())


func test_client_leaves() -> void:
	sim = NetSim.new(get_tree(), {"seed": 8, "latency": 0.05})
	sim.add_host(build_world)
	var leaving := await sim.join(build_world)
	var staying := await sim.join(build_world)
	var gone := []
	sim.host.api.peer_disconnected.connect(func(id: int) -> void: gone.append(id))
	await sim.step(30)
	sim.leave(leaving)
	await sim.step(30)
	assert_eq(gone, [leaving.id], "the host heard the client leave")
	assert_eq(Array(sim.host.api.get_peers()), [staying.id])
	assert_eq(Array(staying.api.get_peers()), [1], "the other client heard it through the host")


func test_host_closes() -> void:
	sim = NetSim.new(get_tree(), {"seed": 9, "latency": 0.05})
	sim.add_host(build_world)
	var lost := []
	for i in 2:
		var client := await sim.join(build_world)
		client.api.server_disconnected.connect(func() -> void: lost.append(client.id))
	await sim.step(30)
	sim.close_host()
	await sim.step(30)
	lost.sort()
	assert_eq(lost, [2, 3], "every client lost the host")
	assert_eq(sim.connected_ids(), [1])


func test_synchronizer_interval_is_refused() -> void:
	sim = NetSim.new(get_tree(), {"seed": 10})
	sim.add_host(build_world)
	await sim.join(build_world)
	spawner(sim.host).spawn(["crate", 1])
	(world(sim.host).get_node("Crate1/Sync") as MultiplayerSynchronizer).replication_interval = 0.05
	await sim.step(10)
	assert_eq(sim.problems.size(), 1, "an interval is reported")
	assert_string_contains(sim.problems[0], "wall clock")
	sim.dispose()

	sim = NetSim.new(get_tree(), {"seed": 10, "zero_intervals": true})
	sim.add_host(build_world)
	await sim.join(build_world)
	spawner(sim.host).spawn(["crate", 1])
	(world(sim.host).get_node("Crate1/Sync") as MultiplayerSynchronizer).replication_interval = 0.05
	await sim.step(10)
	assert_eq(sim.problems, PackedStringArray(), "with zero_intervals it is set to 0 instead")
	assert_eq(sim.intervals_zeroed.size(), 1)


func test_a_secret_sent_to_an_observer_is_found() -> void:
	# game, differs over the whole match, differs before the reveal
	for row: Array in [["correct", false, false], ["reveal", true, false], ["broadcast", true, true], ["timing", true, true], ["chatty", false, false]]:
		var whole := await round_sent_to_observer(row[0], [2, 5])
		assert_gt(whole.size(), 5, "%s: the observer was sent something" % row[0])
		assert_eq(whole != await round_sent_to_observer(row[0], [5, 2]), row[1], "%s: the whole match differs" % row[0])
		var before := await round_sent_to_observer(row[0], [2, 5], REVEAL)
		assert_lt(before.size(), whole.size(), "%s: stops before the reveal" % row[0])
		assert_eq(before != await round_sent_to_observer(row[0], [5, 2], REVEAL), row[2], "%s: differs before the reveal" % row[0])
		assert_eq(round_problems, PackedStringArray())


func test_a_secret_check_on_a_lossy_network_is_reported() -> void:
	var settings := {"loss": 0.2, "jitter": 0.02}
	var first := await round_sent_to_observer("chatty", [2, 5], REVEAL, settings)
	assert_eq(round_problems.size(), 1)
	assert_string_contains(round_problems[0], "sent_to: loss, jitter")
	# Why: a correct game differs there, since the players' private messages move the shared random stream.
	assert_ne(await round_sent_to_observer("chatty", [5, 1], REVEAL, settings), first, "the false alarm the report is about")


func test_a_secret_check_on_a_slow_upload_is_reported() -> void:
	await round_sent_to_observer("correct", [2, 5], REVEAL, {"upload_bytes_per_second": 1000.0})
	assert_eq(round_problems.size(), 1)
	assert_string_contains(round_problems[0], "upload_bytes_per_second")


func test_unknown_setting_is_reported() -> void:
	sim = NetSim.new(get_tree(), {"lose": 0.1})
	assert_eq(sim.problems.size(), 1)
	assert_string_contains(sim.problems[0], "unknown setting 'lose'")


func test_seven_hundred_frames_are_fast() -> void:
	var started := Time.get_ticks_usec()
	await crate_run(1, 0.05)
	await sim.step(340)
	var ms := (Time.get_ticks_usec() - started) / 1000.0
	gut.p("netsim: %d frames, 4 peers, %.0f ms" % [sim.frame, ms])
	assert_lt(ms, 3000.0, "%d frames took %.0f ms" % [sim.frame, ms])
