# Godot's high-level multiplayer (SceneMultiplayer, MultiplayerSpawner, MultiplayerSynchronizer, @rpc) for a host and
# clients in one process, over a simulated network with latency, jitter, loss, stalls and outages that come from one
# seed. Copy this file and net_sim_peer.gd into the game's test folder and use it from GUT (or any test that can await):
#
#   var sim := NetSim.new(get_tree(), {"seed": 1, "latency": 0.05, "jitter": 0.02, "loss": 0.05})
#   var host := sim.add_host(build_world)            # build_world(branch: Node) adds the game's nodes to a peer
#   var client := await sim.join(build_world)
#   await sim.step(300, func(frame: int) -> void: move_things(host.branch, sim.delta))
#   assert_eq(sim.differences(^"World", {"position": 0.01}), PackedStringArray())
#   sim.dispose()                                     # always, or the next test inherits the branches
#
# Each peer is a branch under the root with its own SceneMultiplayer (SceneTree.set_multiplayer). Every frame the
# harness advances its own clock by 1 / frame_rate, delivers what is due, then polls the host and the clients in id
# order. Godot's own delta is real time: move game state by sim.delta (or by frames) in the step callback, not by
# _process's delta, or two runs of the same seed differ.
#
# What it cannot simulate: MultiplayerSynchronizer.replication_interval and delta_interval, and SceneMultiplayer's
# auth_timeout, are timed by the wall clock (OS.get_ticks_usec), which no script can fake. A synchronizer with an
# interval is reported in `problems` unless the settings ask for "zero_intervals", which sets them to 0 for the run
# and lists them in `intervals_zeroed`; an auth_callback is reported too. ENet itself (its real retransmit timing,
# fragmentation, sockets) is soak's job. Clients reach each other through the host (server relay), as with ENet.
class_name NetSim
extends RefCounted

## ENet's default MTU: an unreliable message larger than this goes as fragments and is lost with any of them.
const FRAGMENT_BYTES := 1392
const SETTINGS := ["seed", "frame_rate", "latency", "jitter", "loss", "hiccups_per_second", "hiccup_seconds",
	"upload_bytes_per_second", "timeout", "zero_intervals"]

# Settings (see SETTINGS); every random choice comes from seed.
var seed_value := 1
var frame_rate := 60.0
## One way, in seconds.
var latency := 0.03
## Extra delay of each packet, from 0 to this; unreliable packets can overtake each other.
var jitter := 0.0
## The share of packets lost. A reliable packet is never lost: each loss costs it a round trip.
var loss := 0.0
## How often a sender stalls for a moment (a congested route, Wi-Fi), holding everything it sends meanwhile.
var hiccups_per_second := 0.0
## How long a stall lasts: from half this to this.
var hiccup_seconds := 0.0
## A sender's upload in bytes a second, 0 for unlimited: what it sends queues behind what it is still sending.
var upload_bytes_per_second := 0.0
## How long a peer may be silent (an outage or a hitch) before the other end drops it. ENet takes 5 to 30 s.
var timeout := 10.0
var zero_intervals := false

var tree: SceneTree
var frame := 0
var now := 0.0
## The simulated length of a frame, 1 / frame_rate.
var delta := 1.0 / 60.0
var peers := {}                 # id -> NetSimPeer
var host: NetSimPeer
## Every send: "frame from>to channel mode bytes hash", plus " lost" for one the network dropped.
var sends: PackedStringArray = []
## What the harness could not simulate or found wrong in the setup.
var problems: PackedStringArray = []
var intervals_zeroed: PackedStringArray = []

var _rng := RandomNumberGenerator.new()
var _order := 0
var _in_flight: Array = []      # [deliver_at, order, from, to, data, mode, channel]
var _last_reliable := {}        # "from>to#channel" -> deliver_at
var _last_ordered := {}         # "from>to#channel" -> order delivered last
var _sending_until := {}        # sender id -> when its upload is free
var _hiccups := {}              # sender id -> [next stall, stall ends]
var _down := {}                 # peer id -> until: its links drop unreliable packets and hold reliable ones
var _silent := {}               # client id -> {"from", "until", "timed_out"}: its link to the host silent, for the timeout
var _events: Array = []         # [at, order, target id, kind, remote id]
var _stats := {}                # sender id -> {bytes, messages, lost, lost_bytes, repeats}
var _sent_this_frame := {}      # sender id -> {"to:hash": true}
var _synchronizers: Array[MultiplayerSynchronizer] = []
var _rpc_calls := {}            # "method#seq" -> [frame, caller id, the peers the caller knew]
var _rpc_runs := {}             # "method#seq" -> {peer id: count}
var _watch: Array = []          # [container, property]
var _last_value := {}           # "peer|container/name|property" -> value
var _still := {}                # same key -> frames the observer saw it still while its authority moved it
var _worst_stuck := {}          # "observer|container/name" -> frames
var _reported := {}             # problems already reported once
var _poll_was := true
var _sleep_was := 0
var _disposed := false


func _init(scene_tree: SceneTree, settings: Dictionary = {}) -> void:
	tree = scene_tree
	for key: String in settings:
		if key not in SETTINGS:
			problems.append("unknown setting '%s' (settings: %s)" % [key, ", ".join(SETTINGS)])
			continue
		if key == "seed":
			seed_value = int(settings[key])
		else:
			set(key, settings[key])
	_rng.seed = seed_value
	delta = 1.0 / frame_rate
	# The harness polls every peer itself, in a fixed order, and steps frames as fast as the machine allows: headless
	# Godot otherwise sleeps about 7 ms a frame (low processor mode).
	_poll_was = tree.multiplayer_poll
	tree.multiplayer_poll = false
	_sleep_was = OS.low_processor_usage_mode_sleep_usec
	OS.low_processor_usage_mode_sleep_usec = 0
	tree.node_added.connect(_on_node_added)


## The host, peer 1. build(branch) adds the game's nodes; it runs once the branch has its SceneMultiplayer.
func add_host(build: Callable = Callable()) -> NetSimPeer:
	assert(host == null, "NetSim has a host already")
	host = _add_peer(1, build)
	host.joined_frame = frame
	return host


## A client that starts joining now; NetSim.join also waits until it has.
func add_client(build: Callable = Callable()) -> NetSimPeer:
	assert(host != null, "add the host before the clients")
	var id := 2
	while peers.has(id):
		id += 1
	var client := _add_peer(id, build)
	# The connection reaches both ends a latency later. It is not subject to loss or outages; what runs for real is
	# SceneMultiplayer admitting the peer and telling the others about it.
	_queue_event(now + latency, id, "connect", 1)
	_queue_event(now + latency, 1, "connect", id)
	return client


## Adds a client and steps until its SceneMultiplayer has the host, or max_frames have passed (then it is in problems).
func join(build: Callable = Callable(), max_frames := 600) -> NetSimPeer:
	var client := add_client(build)
	for i in max_frames:
		if client.joined_frame >= 0:
			break
		await step()
	if client.joined_frame < 0:
		problems.append("peer %d did not join within %d frames" % [client.id, max_frames])
	return client


## Runs frames. before_frame(frame) runs first in each, as the game's own work for that frame (move things by delta,
## spawn, call RPCs); then the network delivers what is due and every peer polls, host first.
func step(frames := 1, before_frame: Callable = Callable()) -> void:
	for i in frames:
		frame += 1
		now = frame * delta
		_sent_this_frame.clear()
		if before_frame.is_valid():
			before_frame.call(frame)
		_check_synchronizers()
		_check_timeouts()
		_deliver_due()
		for id: int in _sorted_ids():
			var peer: NetSimPeer = peers[id]
			var paused := peer.is_paused()
			peer.branch.process_mode = Node.PROCESS_MODE_DISABLED if paused else Node.PROCESS_MODE_INHERIT
			if not paused:
				peer.api.poll()
		_observe()
		await tree.process_frame


func run_seconds(seconds: float, before_frame: Callable = Callable()) -> void:
	await step(ceili(seconds * frame_rate), before_frame)


## Cuts every link of a peer for a while: unreliable packets are lost, reliable ones arrive once it is back. Longer
## than `timeout`, and the host and the peer drop each other.
func outage(peer: NetSimPeer, seconds: float) -> void:
	_down[peer.id] = maxf(_down_until(peer.id), now + seconds)
	_mark_silent(peer.id, seconds)


## Freezes a peer for a while: it neither runs nor polls (a loading hitch, a debugger). What reaches it waits for it;
## longer than `timeout`, and the host and the peer drop each other.
func hitch(peer: NetSimPeer, seconds: float) -> void:
	peer.paused_until = maxf(peer.paused_until, now + seconds)
	_mark_silent(peer.id, seconds)


## A client leaving: as multiplayer.multiplayer_peer.close() in the game; the host hears of it a latency later.
func leave(client: NetSimPeer) -> void:
	client.close()


## The host shutting down; every client hears of it a latency later.
func close_host() -> void:
	host.close()


func connected_ids() -> Array[int]:
	var ids: Array[int] = []
	for id: int in _sorted_ids():
		var peer: NetSimPeer = peers[id]
		if peer.joined_frame >= 0 and peer.left_frame < 0:
			ids.append(id)
	return ids


## Every send's description, hashed: the same seed and the same game give the same traffic.
func traffic_hash() -> String:
	return "\n".join(sends).md5_text()


## Every send to a peer, as the network carried it, up to but not including before_frame (-1: all of them): the check that
## nobody is sent a secret. Play the same match twice with only the secret changed (two votes swapped, two hands swapped)
## and compare what an observer who must not know was sent; a leak shows in the bytes, the size or the timing:
##
##   assert_eq(second.sent_to(observer, reveal_frame), first.sent_to(observer, reveal_frame))
##
## A difference is a leak only when all three hold; each broken one makes a correct game differ:
## - loss, jitter, hiccups_per_second and upload_bytes_per_second are 0 (reported in `problems` otherwise): every peer
##   draws from one random stream and queues for one upload, so more private traffic to one moves what the others get;
## - the public results are the same in both runs (swapped votes still add up to the same);
## - before_frame is the frame of the reveal: after it a correct game sends different values.
func sent_to(peer: NetSimPeer, before_frame := -1) -> PackedStringArray:
	if loss > 0.0 or jitter > 0.0 or hiccups_per_second > 0.0 or upload_bytes_per_second > 0.0:
		_report_once("sent_to: loss, jitter, hiccups_per_second and upload_bytes_per_second must be 0, or a secret changes the network of peers it was not sent to")
	var out: PackedStringArray = []
	for line in sends:
		if before_frame >= 0 and line.get_slice(" ", 0).to_int() >= before_frame:
			break
		if (">%d c" % peer.id) in line:
			out.append(line)
	return out


## Per sender: bytes and messages sent, lost (and their bytes), and repeats (the same bytes to the same peer again in
## the same frame).
func traffic() -> Dictionary:
	return _stats.duplicate(true)


# --- Checks -----------------------------------------------------------------------------------------------------------

## Every difference between peers under container (a path inside each branch): each child the host has, as its
## multiplayer authority has it, against every other connected peer's copy. properties maps a property to its
## tolerance (0 for exact). Also lists children missing on a peer, or present only there. Empty when the world agrees.
func differences(container: NodePath, properties: Dictionary, max_lines := 20) -> PackedStringArray:
	var out: PackedStringArray = []
	var host_root := host.branch.get_node_or_null(container)
	if host_root == null:
		return PackedStringArray(["the host has no %s" % container])
	var ids := connected_ids()
	for node: Node in host_root.get_children():
		var authority := node.get_multiplayer_authority()
		var truth_peer: NetSimPeer = peers.get(authority, host) if authority in ids else host
		var truth_root := truth_peer.branch.get_node_or_null(container)
		var truth := truth_root.get_node_or_null(NodePath(node.name)) if truth_root != null else null
		if truth == null:
			_add_line(out, "%s: its authority, peer %d, does not have it" % [node.name, authority], max_lines)
			continue
		for id in ids:
			if id == truth_peer.id:
				continue
			var root: Node = peers[id].branch.get_node_or_null(container)
			var seen := root.get_node_or_null(NodePath(node.name)) if root != null else null
			if seen == null:
				_add_line(out, "%s: missing on peer %d" % [node.name, id], max_lines)
				continue
			for property: String in properties:
				if property not in truth:
					_add_line(out, "%s has no property '%s'" % [node.name, property], max_lines)
					continue
				var a: Variant = seen.get(property)
				var b: Variant = truth.get(property)
				if not _close_enough(a, b, float(properties[property])):
					_add_line(out, "%s on peer %d: %s %s, peer %d has %s" % [node.name, id, property, a, truth_peer.id, b], max_lines)
	for id in ids:
		if id == 1:
			continue
		var root: Node = peers[id].branch.get_node_or_null(container)
		if root == null:
			continue
		for node: Node in root.get_children():
			if host_root.get_node_or_null(NodePath(node.name)) == null:
				_add_line(out, "%s: on peer %d but not on the host" % [node.name, id], max_lines)
	return out


## Call where the game calls a reliable broadcast RPC (rpc(), not rpc_id): which call it is and who made it.
func rpc_called(caller: Node, method: StringName, seq: int) -> void:
	_rpc_calls["%s#%d" % [method, seq]] = [frame, caller.multiplayer.get_unique_id(), Array(caller.multiplayer.get_peers())]


## Call at the top of the RPC's handler on every peer.
func rpc_ran(handler: Node, method: StringName, seq: int) -> void:
	var key := "%s#%d" % [method, seq]
	var runs: Dictionary = _rpc_runs.get_or_add(key, {})
	var id := handler.multiplayer.get_unique_id()
	runs[id] = int(runs.get(id, 0)) + 1


## Broadcasts of method that did not run exactly once on every peer the caller knew when it called and that is still
## connected (the caller too when call_local), or that ran more than once anywhere. A client's rpc() reaches only the
## peers its SceneMultiplayer knows: one that joined less than a round trip earlier, or whose announcement is held up
## by an outage, misses it, on ENet as here.
func rpc_problems(method: StringName, call_local := false, max_lines := 20) -> PackedStringArray:
	var out: PackedStringArray = []
	var keys := _rpc_calls.keys()
	keys.sort_custom(func(a: String, b: String) -> bool: return int(a.get_slice("#", 1)) < int(b.get_slice("#", 1)))
	for key: String in keys:
		if key.get_slice("#", 0) != String(method):
			continue
		var caller: int = _rpc_calls[key][1]
		var knew: Array = _rpc_calls[key][2]
		var runs: Dictionary = _rpc_runs.get(key, {})
		for id: int in _sorted_ids():
			var count := int(runs.get(id, 0))
			var expected := 1 if id in knew or (id == caller and call_local) else 0
			if peers[id].left_frame >= 0 or (expected == 0 and count <= 1 and id != caller):
				continue
			if count != expected:
				_add_line(out, "%s ran %d times on peer %d (expected %d)" % [key, count, id, expected], max_lines)
	return out


## Watches property of every child of container: movement that never reaches someone shows in stuck(). A node a peer
## does not have yet counts as standing still there: call reset_stuck() once the spawns have reached everyone.
func watch_motion(container: NodePath, property := "position") -> void:
	_watch.append([container, property])


## Observer and node pairs that saw the node stand still for more than seconds of its authority moving it (frames it
## stood still for its authority too do not count).
func stuck(seconds: float) -> PackedStringArray:
	var limit := int(seconds * frame_rate)
	var out: PackedStringArray = []
	var keys := _worst_stuck.keys()
	keys.sort()
	for key: String in keys:
		if _worst_stuck[key] > limit:
			out.append("peer %s saw %s stand still for %d frames while it moved" % [key.get_slice("|", 0), key.get_slice("|", 1), _worst_stuck[key]])
	return out


func reset_stuck() -> void:
	_worst_stuck.clear()


## Frees every branch, then the peers and their SceneMultiplayers, and restores the tree. In this order nothing is
## left behind and no engine error is printed.
func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	if tree.node_added.is_connected(_on_node_added):
		tree.node_added.disconnect(_on_node_added)
	for id: int in _sorted_ids():
		var peer: NetSimPeer = peers[id]
		if is_instance_valid(peer.branch):
			peer.branch.free()
	for id: int in _sorted_ids():
		var peer: NetSimPeer = peers[id]
		peer.api.multiplayer_peer = null
		tree.set_multiplayer(null, NodePath("/root/" + _branch_name(id)))
		peer.api = null
		peer.sim = null
	peers.clear()
	host = null
	_in_flight.clear()
	_synchronizers.clear()
	tree.multiplayer_poll = _poll_was
	OS.low_processor_usage_mode_sleep_usec = _sleep_was


# --- The network ------------------------------------------------------------------------------------------------------

## Called by NetSimPeer for each target of a packet.
func send_packet(from: NetSimPeer, to: int, data: PackedByteArray, mode: int, channel: int) -> void:
	var size := data.size()
	var reliable := mode == MultiplayerPeer.TRANSFER_MODE_RELIABLE
	var stats: Dictionary = _stats.get_or_add(from.id, {"bytes": 0, "messages": 0, "lost": 0, "lost_bytes": 0, "repeats": 0})
	var digest := hash(data)
	var line := "%d %d>%d c%d %s %d %x" % [frame, from.id, to, channel, ["u", "o", "r"][mode], size, digest]
	var down_until := maxf(_down_until(from.id), _down_until(to))
	var fragments := maxi(1, ceili(size / float(FRAGMENT_BYTES)))
	if not reliable:
		var message_loss := 1.0 - pow(1.0 - loss, fragments)
		var roll := _rng.randf() if loss > 0.0 else 1.0
		if down_until > now or roll < message_loss:
			sends.append(line + " lost")
			stats.lost += 1
			stats.lost_bytes += size
			return
	sends.append(line)
	stats.bytes += size
	stats.messages += 1
	var seen: Dictionary = _sent_this_frame.get_or_add(from.id, {})
	var sent := "%d:%d" % [to, digest]
	if seen.has(sent):
		stats.repeats += 1
	seen[sent] = true

	var at := now + latency + (_rng.randf() * jitter if jitter > 0.0 else 0.0)
	if reliable and loss > 0.0:
		# Each lost fragment is sent again a round trip later, and the message waits for its slowest fragment.
		var resends := 0
		for f in fragments:
			var tries := 0
			while tries < 50 and _rng.randf() < loss:
				tries += 1
			resends = maxi(resends, tries)
		at += resends * 2.0 * latency
	if upload_bytes_per_second > 0.0:
		var start := maxf(now, float(_sending_until.get(from.id, 0.0)))
		var done := start + size / upload_bytes_per_second
		_sending_until[from.id] = done
		at += done - now
	if down_until > now:
		at = maxf(at, down_until + latency)
	at = maxf(at, _hiccup_ends(from.id) + latency)
	var key := "%d>%d#%d" % [from.id, to, channel]
	if reliable:
		# ENet keeps reliable order per channel: a later packet waits for an earlier one held back by loss.
		at = maxf(at, float(_last_reliable.get(key, 0.0)))
		_last_reliable[key] = at
	_order += 1
	_in_flight.append([at, _order, from.id, to, data, mode, channel])


## Called by NetSimPeer when it closes or drops a peer: the other end hears of it a latency later (at once if forced).
func notify_disconnect(from: int, to: int, force := false) -> void:
	_queue_event(now if force else now + latency, to, "disconnect", from)
	if from == 1 or to == 1:
		var client: int = to if from == 1 else from
		if peers.has(client) and peers[client].left_frame < 0:
			peers[client].left_frame = frame


# --- Inside -----------------------------------------------------------------------------------------------------------

func _add_peer(id: int, build: Callable) -> NetSimPeer:
	var branch := Node.new()
	branch.name = _branch_name(id)
	tree.root.add_child(branch)
	var api := SceneMultiplayer.new()
	tree.set_multiplayer(api, branch.get_path())
	var peer := NetSimPeer.new(id)
	peer.sim = self
	peer.branch = branch
	peer.api = api
	api.multiplayer_peer = peer
	if id != 1:
		api.connected_to_server.connect(func() -> void: peer.joined_frame = frame)
		# Over several lines: gdtoolkit's parser cannot read an if in a one-line function.
		api.server_disconnected.connect(func() -> void:
			if peer.left_frame < 0:
				peer.left_frame = frame)
	peers[id] = peer
	if build.is_valid():
		build.call(branch)
	if api.auth_callback.is_valid():
		problems.append("peer %d has an auth_callback: its timeout runs on the wall clock" % id)
	return peer


func _branch_name(id: int) -> String:
	return "NetSimPeer%d" % id


func _sorted_ids() -> Array:
	var ids := peers.keys()
	ids.sort()
	return ids


func _queue_event(at: float, target: int, kind: String, remote: int) -> void:
	_order += 1
	_events.append([at, _order, target, kind, remote])


func _down_until(id: int) -> float:
	return float(_down.get(id, 0.0))


# A link between the host and a client is silent while either end is: an outage or a hitch on the host silences every
# link, one on a client its own. Windows that touch merge, so the timeout counts from the first.
func _mark_silent(id: int, seconds: float) -> void:
	var clients: Array = [id] if id != 1 else connected_ids().filter(func(other: int) -> bool: return other != 1)
	for client: int in clients:
		var window: Dictionary = _silent.get(client, {})
		if window.is_empty() or float(window.until) < now:
			window = {"from": now, "until": now + seconds, "timed_out": false}
		else:
			window.until = maxf(float(window.until), now + seconds)
		_silent[client] = window


func _hiccup_ends(id: int) -> float:
	if hiccups_per_second <= 0.0:
		return 0.0
	if not _hiccups.has(id):
		_hiccups[id] = [now + _next_interval(), 0.0]
	var h: Array = _hiccups[id]
	# Stalls come whether or not the peer sends: draw every one due by now, each starting where it was due.
	while now >= h[0]:
		var length := hiccup_seconds * (0.5 + 0.5 * _rng.randf())
		h = [h[0] + length + _next_interval(), h[0] + length]
	_hiccups[id] = h
	return h[1] if h[1] > now else 0.0


func _next_interval() -> float:
	return -log(1.0 - _rng.randf()) / hiccups_per_second


func _check_timeouts() -> void:
	for client: int in _silent.keys():
		var window: Dictionary = _silent[client]
		if window.timed_out or now - float(window.from) < timeout or now > float(window.until) + 1e-9:
			continue
		window.timed_out = true
		# Both ends give up on a silent link: the host drops the client, the client loses the host.
		_queue_event(now, client, "disconnect", 1)
		_queue_event(now, 1, "disconnect", client)
		if peers.has(client) and peers[client].left_frame < 0:
			peers[client].left_frame = frame


func _deliver_due() -> void:
	_events.sort_custom(_by_time)
	while not _events.is_empty() and _events[0][0] <= now + 1e-9:
		var event: Array = _events.pop_front()
		# A client that closed before its connection reached the host never arrives there.
		var remote: NetSimPeer = peers.get(event[4])
		if event[3] == "connect" and remote != null and remote.status == MultiplayerPeer.CONNECTION_DISCONNECTED:
			continue
		if peers.has(event[2]):
			peers[event[2]].queue_event(event[3], event[4])
	if _in_flight.is_empty():
		return
	_in_flight.sort_custom(_by_time)
	var held: Array = []
	while not _in_flight.is_empty() and _in_flight[0][0] <= now + 1e-9:
		var p: Array = _in_flight.pop_front()
		var target: NetSimPeer = peers.get(p[3])
		if target == null or not target.connected.has(p[2]):
			continue
		# An outage that began while the packet was on its way: unreliable ones are lost, reliable ones wait for it.
		var down_until := maxf(_down_until(p[2]), _down_until(p[3]))
		if down_until > now:
			if p[5] == MultiplayerPeer.TRANSFER_MODE_RELIABLE:
				p[0] = down_until + latency
				held.append(p)
			else:
				var stats: Dictionary = _stats[p[2]]
				stats.lost += 1
				stats.lost_bytes += p[4].size()
			continue
		if p[5] == MultiplayerPeer.TRANSFER_MODE_UNRELIABLE_ORDERED:
			var key := "%d>%d#%d" % [p[2], p[3], p[6]]
			if int(_last_ordered.get(key, 0)) > int(p[1]):
				continue
			_last_ordered[key] = p[1]
		target.inbox.append([p[2], p[4], p[5], p[6]])
	_in_flight.append_array(held)


func _report_once(line: String) -> void:
	if not _reported.has(line):
		_reported[line] = true
		problems.append(line)


func _by_time(a: Array, b: Array) -> bool:
	return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1])


func _on_node_added(node: Node) -> void:
	if node is MultiplayerSynchronizer:
		for peer: NetSimPeer in peers.values():
			if peer.branch.is_ancestor_of(node):
				_synchronizers.append(node)
				return


func _check_synchronizers() -> void:
	var live: Array[MultiplayerSynchronizer] = []
	for sync in _synchronizers:
		if not is_instance_valid(sync):
			continue
		live.append(sync)
		if sync.replication_interval > 0.0 or sync.delta_interval > 0.0:
			var where := str(sync.get_path())
			if zero_intervals:
				sync.replication_interval = 0.0
				sync.delta_interval = 0.0
				if where not in intervals_zeroed:
					intervals_zeroed.append(where)
			else:
				var line := "%s has replication_interval %s and delta_interval %s: Godot times them by the wall clock, so the run is neither repeatable nor fast. Set them to 0 in the test, or pass \"zero_intervals\": true" % [where, sync.replication_interval, sync.delta_interval]
				if line not in problems:
					problems.append(line)
	_synchronizers = live


func _observe() -> void:
	if _watch.is_empty():
		return
	var ids := connected_ids()
	for watched: Array in _watch:
		var container: NodePath = watched[0]
		var property: String = watched[1]
		var host_root := host.branch.get_node_or_null(container)
		if host_root == null:
			continue
		for node: Node in host_root.get_children():
			var authority := node.get_multiplayer_authority()
			if authority not in ids:
				continue
			var authority_root: Node = peers[authority].branch.get_node_or_null(container)
			var truth := authority_root.get_node_or_null(NodePath(node.name)) if authority_root != null else null
			if truth != null and property not in truth:
				_report_once("watch_motion: %s has no property '%s'" % [node.name, property])
				continue
			var moved := _changed(authority, container, node.name, property)
			for id in ids:
				if id == authority or peers[id].is_paused():
					continue
				var key := "%d|%s/%s|%s" % [id, container, node.name, property]
				# Only the frames its authority moved it count: a node that stops and starts again is not frozen.
				if _changed(id, container, node.name, property):
					_still[key] = 0
				elif moved:
					_still[key] = int(_still.get(key, 0)) + 1
					var stuck_key := "%d|%s/%s" % [id, container, node.name]
					_worst_stuck[stuck_key] = maxi(int(_worst_stuck.get(stuck_key, 0)), int(_still[key]))


# Whether a peer's copy of a node's property changed since the last frame (missing counts as standing still).
func _changed(id: int, container: NodePath, node_name: String, property: String) -> bool:
	var root: Node = peers[id].branch.get_node_or_null(container)
	var node := root.get_node_or_null(NodePath(node_name)) if root != null else null
	var key := "%d|%s/%s|%s" % [id, container, node_name, property]
	if node == null:
		return false
	var value: Variant = node.get(property)
	var changed: bool = _last_value.has(key) and not _close_enough(value, _last_value[key], 0.0)
	_last_value[key] = value
	return changed


func _close_enough(a: Variant, b: Variant, tolerance: float) -> bool:
	if typeof(a) != typeof(b):
		return false
	match typeof(a):
		TYPE_FLOAT, TYPE_INT:
			return absf(float(a) - float(b)) <= tolerance
		TYPE_VECTOR2, TYPE_VECTOR3, TYPE_VECTOR4:
			return (a - b).length() <= tolerance
		TYPE_VECTOR2I, TYPE_VECTOR3I, TYPE_VECTOR4I:
			return (a - b).length() <= tolerance
		TYPE_QUATERNION:
			return a.angle_to(b) <= tolerance
		TYPE_TRANSFORM2D:
			return (a.origin - b.origin).length() <= tolerance and absf(angle_difference(a.get_rotation(), b.get_rotation())) <= tolerance
		TYPE_TRANSFORM3D:
			return (a.origin - b.origin).length() <= tolerance and a.basis.get_rotation_quaternion().angle_to(b.basis.get_rotation_quaternion()) <= tolerance
		TYPE_COLOR:
			return absf(a.r - b.r) <= tolerance and absf(a.g - b.g) <= tolerance and absf(a.b - b.b) <= tolerance and absf(a.a - b.a) <= tolerance
	return a == b


func _add_line(out: PackedStringArray, line: String, max_lines: int) -> void:
	if out.size() < max_lines:
		out.append(line)
	elif out.size() == max_lines:
		out.append("...")
