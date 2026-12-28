# A TCP relay that adds latency, stalls and dropped connections to real sockets on this machine, for games that net_sim.gd
# cannot run: WebSocketMultiplayerPeer, an auth_callback, or plain TCP. The game's own server and clients run unchanged;
# the clients connect to the relay's port instead of the server's. (ENet is UDP: use net_sim.gd for it.)
# Copy this file into the game's test folder and use it from GUT (or any test that can await):
#
#   var proxy := LagProxy.new()
#   add_child_autofree(proxy)
#   assert_eq(proxy.start(server_port), OK)
#   proxy.latency = 0.15                                  # one way, so 300 ms round trip
#   client.create_client("ws://127.0.0.1:%d" % proxy.port)
#   ...
#   proxy.blackout(5.0)                                   # nothing passes for 5 s, then everything arrives
#   proxy.cut()                                           # every connection drops, as when a phone changes network
#
# TCP never loses data: what a player sees of packet loss is delay (a resend), so there is no loss setting; use jitter
# and blackout. It runs on the wall clock and real sockets, so no two runs are the same: assert on outcomes (everyone has
# the board, nobody was dropped), with time to spare. It moves data once a frame, so a delay is right to a frame or two.
class_name LagProxy
extends Node

## Data held for one direction of one connection before the relay stops reading, as a full TCP window would.
const MAX_HELD_BYTES := 1 << 20

## One way, in seconds. A change applies to data that arrives from then on.
var latency := 0.0
## Extra delay from 0 to this, in seconds. TCP keeps the order, so a late chunk holds back those behind it.
var jitter := 0.0
## The port clients connect to, on 127.0.0.1; 0 until start().
var port := 0

var _server := TCPServer.new()
var _target_port := 0
var _links: Array[LagProxyLink] = []
var _blackout_until := 0


## Relays 127.0.0.1:port (a free port, unless listen_port names one) to 127.0.0.1:target_port.
func start(target_port: int, listen_port := 0) -> Error:
	var err := _server.listen(listen_port, "127.0.0.1")
	if err != OK:
		return err
	_target_port = target_port
	port = _server.get_local_port()
	return OK


## From now, nothing passes in either direction for this long, new connections included. No connection is closed: what was
## sent meanwhile arrives afterwards.
func blackout(seconds: float) -> void:
	_blackout_until = maxi(_blackout_until, Time.get_ticks_usec() + int(seconds * 1e6))


## Drops every open connection at both ends, with the data on its way. New connections are accepted.
func cut() -> void:
	for link in _links:
		link.close()
	_links.clear()


## Connections open through the relay now.
func connection_count() -> int:
	return _links.size()


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS      # a paused game does not pause the network


func _exit_tree() -> void:
	cut()
	_server.stop()


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if now < _blackout_until:
		return
	while _server.is_connection_available():
		_links.append(LagProxyLink.new(_server.take_connection(), _target_port))
	var open: Array[LagProxyLink] = []
	for link in _links:
		if link.relay(now, latency, jitter):
			open.append(link)
	_links = open


# The inner classes carry the file's name so that they never clash with a game's own class_name.
class LagProxyLink:
	var _client: StreamPeerTCP
	var _upstream := StreamPeerTCP.new()
	var _ready := false
	var _close_at := 0
	var _to_server := LagProxyDirection.new()
	var _to_client := LagProxyDirection.new()

	func _init(client: StreamPeerTCP, target_port: int) -> void:
		_client = client
		_client.set_no_delay(true)
		_upstream.connect_to_host("127.0.0.1", target_port)

	## Moves what is due. False once the connection is over and what it still carried has been delivered.
	func relay(now: int, latency: float, jitter: float) -> bool:
		_client.poll()
		_upstream.poll()
		if _upstream.get_status() == StreamPeerTCP.STATUS_CONNECTING:
			return true
		if not _ready and _upstream.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			_ready = true
			_upstream.set_no_delay(true)
		_to_server.pump(_client, _upstream, now, latency, jitter)
		_to_client.pump(_upstream, _client, now, latency, jitter)
		# One end closed: the other hears of it after the data that was sent before.
		var client_open := _client.get_status() == StreamPeerTCP.STATUS_CONNECTED
		var upstream_open := _upstream.get_status() == StreamPeerTCP.STATUS_CONNECTED
		if client_open and upstream_open:
			return true
		# The close itself takes the latency too, from when it is first seen: the data ahead of it is on its way meanwhile.
		if _close_at == 0:
			_close_at = now + int(latency * 1e6)
		if (client_open and _to_client.is_pending()) or (upstream_open and _to_server.is_pending()):
			return true
		if now < _close_at:
			return true
		close()
		return false

	func close() -> void:
		_client.disconnect_from_host()
		_upstream.disconnect_from_host()


class LagProxyDirection:
	var _chunks: Array = []        # [due_usec, bytes], in the order sent
	var _held := 0
	var _last_due := 0

	func is_pending() -> bool:
		return not _chunks.is_empty()

	func pump(from: StreamPeerTCP, to: StreamPeerTCP, now: int, latency: float, jitter: float) -> void:
		if from.get_status() == StreamPeerTCP.STATUS_CONNECTED and _held < MAX_HELD_BYTES:
			var available := from.get_available_bytes()
			if available > 0:
				var got: Array = from.get_partial_data(mini(available, MAX_HELD_BYTES - _held))
				var data: PackedByteArray = got[1]
				if got[0] == OK and not data.is_empty():
					# Never before the chunk ahead of it: TCP delivers in order.
					_last_due = maxi(_last_due, now + int((latency + randf() * jitter) * 1e6))
					_chunks.append([_last_due, data])
					_held += data.size()
		while not _chunks.is_empty() and _chunks[0][0] <= now and to.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			var chunk: PackedByteArray = _chunks[0][1]
			var put: Array = to.put_partial_data(chunk)
			if put[0] != OK:
				to.disconnect_from_host()
				return
			_held -= put[1]
			if put[1] < chunk.size():
				_chunks[0][1] = chunk.slice(put[1])     # the receiver is slow: the rest goes next frame
				return
			_chunks.pop_front()
