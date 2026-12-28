# The TCP relay (ci/godot/templates/netsim/lag_proxy.gd) between a real WebSocket server and clients that authenticate,
# which NetSim cannot run, and between plain TCP sockets. Real sockets and the wall clock: the limits leave room.
extends GutTest

const AUTH_KEY := "build-7"

var proxy: LagProxy
var server: Table
var _clients: Array[Table] = []


func before_each() -> void:
	proxy = LagProxy.new()
	add_child(proxy)


func after_each() -> void:
	for table: Table in _clients + ([server] if server != null else []):
		table.close()
	_clients.clear()
	server = null
	proxy.free()
	await wait_process_frames(2)


# --- The game: one table of numbers, sent whole after every change ---------------------------------------------------

class Table extends Node:
	var board: Array = []
	var echoes := 0
	var joined := false
	var lost := false
	var api := SceneMultiplayer.new()

	func open(branch_name: String, parent: Node) -> void:
		var branch := Node.new()
		branch.name = branch_name
		parent.add_child(branch)
		parent.get_tree().set_multiplayer(api, branch.get_path())
		api.server_relay = false
		name = "Table"
		branch.add_child(self)

	func close() -> void:
		var branch := get_parent()
		if api.multiplayer_peer != null:
			api.multiplayer_peer.close()
		get_tree().set_multiplayer(null, branch.get_path())
		branch.free()

	@rpc("any_peer", "reliable")
	func add(number: int) -> void:
		board.append(number)
		send_all()

	@rpc("authority", "reliable")
	func whole(numbers: Array) -> void:
		board = numbers

	@rpc("any_peer", "reliable")
	func ping() -> void:
		pong.rpc_id(multiplayer.get_remote_sender_id())

	@rpc("authority", "reliable")
	func pong() -> void:
		echoes += 1

	func send_all() -> void:
		for id in multiplayer.get_peers():
			whole.rpc_id(id, board)


func host() -> int:
	var port := free_port()
	server = Table.new()
	server.open("Server", self)
	server.api.auth_callback = func(id: int, data: PackedByteArray) -> void:
		if data.get_string_from_utf8() == AUTH_KEY:
			server.api.complete_auth(id)
		else:
			server.api.disconnect_peer(id)
	server.api.peer_connected.connect(func(id: int) -> void: server.whole.rpc_id(id, server.board))
	var peer := WebSocketMultiplayerPeer.new()
	assert_eq(peer.create_server(port, "127.0.0.1"), OK)
	server.api.multiplayer_peer = peer
	return port


func join() -> Table:
	var client := Table.new()
	_clients.append(client)
	client.open("Client%d" % _clients.size(), self)
	client.api.auth_callback = func(_id: int, _data: PackedByteArray) -> void: pass
	client.api.peer_authenticating.connect(func(id: int) -> void:
		client.api.send_auth(id, AUTH_KEY.to_utf8_buffer())
		client.api.complete_auth(id))
	client.api.connected_to_server.connect(func() -> void: client.joined = true)
	client.api.server_disconnected.connect(func() -> void: client.lost = true)
	connect_through(client)
	return client


func connect_through(client: Table) -> void:
	client.joined = false
	var peer := WebSocketMultiplayerPeer.new()
	assert_eq(peer.create_client("ws://127.0.0.1:%d" % proxy.port), OK)
	client.api.multiplayer_peer = peer


func free_port() -> int:
	var probe := TCPServer.new()
	probe.listen(0, "127.0.0.1")
	var port := probe.get_local_port()
	probe.stop()
	return port


# --- Scenarios --------------------------------------------------------------------------------------------------------

func test_websocket_with_auth_sees_the_latency() -> void:
	assert_eq(proxy.start(host()), OK)
	var client := join()
	assert_true(await wait_until(func() -> bool: return client.joined, 5.0), "joined with no lag")
	proxy.latency = 0.15
	await wait_seconds(0.2)
	var started := Time.get_ticks_msec()
	client.ping.rpc_id(1)
	assert_true(await wait_until(func() -> bool: return client.echoes == 1, 5.0), "the echo arrives")
	var rtt := Time.get_ticks_msec() - started
	assert_between(rtt, 300, 900, "the round trip has the relay's 300 ms: %d ms" % rtt)


func test_a_late_joiner_gets_the_board_on_a_slow_link() -> void:
	proxy.latency = 0.15
	proxy.jitter = 0.05
	assert_eq(proxy.start(host()), OK)
	server.board = [4, 8, 15]
	var client := join()
	assert_true(await wait_until(func() -> bool: return client.board == [4, 8, 15], 8.0), "the board arrives")
	assert_true(client.joined)


func test_a_blackout_drops_nobody_and_loses_nothing() -> void:
	proxy.latency = 0.02
	assert_eq(proxy.start(host()), OK)
	var one := join()
	var two := join()
	assert_true(await wait_until(func() -> bool: return one.joined and two.joined, 5.0))
	proxy.blackout(5.0)
	for i in 20:
		one.add.rpc_id(1, i)
	await wait_seconds(4.5)
	assert_true(server.board.is_empty(), "nothing passes during the blackout")
	assert_true(await wait_until(func() -> bool: return two.board.size() == 20, 5.0), "everything arrives after it")
	assert_eq(two.board, range(20), "in order")
	assert_false(one.lost or two.lost, "nobody was dropped")
	assert_eq(server.api.get_peers().size(), 2)


func test_a_cut_drops_both_ends_and_a_new_connection_works() -> void:
	assert_eq(proxy.start(host()), OK)
	var client := join()
	assert_true(await wait_until(func() -> bool: return client.joined, 5.0))
	assert_eq(proxy.connection_count(), 1)
	proxy.cut()
	assert_true(await wait_until(func() -> bool: return client.lost and server.api.get_peers().is_empty(), 5.0), "both ends hear")
	server.board = [16, 23]
	connect_through(client)
	assert_true(await wait_until(func() -> bool: return client.board == [16, 23], 5.0), "it joins again")


## More than the relay holds at once, over a jittery link: every byte once and in order, and what was sent before a close
## arrives before the close does.
func test_plain_tcp_keeps_every_byte_then_closes() -> void:
	var listener := TCPServer.new()
	assert_eq(listener.listen(0, "127.0.0.1"), OK)
	assert_eq(proxy.start(listener.get_local_port()), OK)
	proxy.latency = 0.02
	proxy.jitter = 0.02
	var sent := PackedByteArray()
	sent.resize(3 << 20)
	for i in range(0, sent.size() - 3, 4):
		sent.encode_u32(i, i)
	var near := StreamPeerTCP.new()
	near.connect_to_host("127.0.0.1", proxy.port)
	assert_true(await wait_until(func() -> bool: return listener.is_connection_available(), 5.0))
	var far := listener.take_connection()
	var got := PackedByteArray()
	var offset := 0
	var deadline := Time.get_ticks_msec() + 20000
	while far.get_status() == StreamPeerTCP.STATUS_CONNECTED and Time.get_ticks_msec() < deadline:
		near.poll()
		if offset < sent.size() and near.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			offset += near.put_partial_data(sent.slice(offset, offset + (1 << 18)))[1]
			if offset == sent.size():
				near.disconnect_from_host()
		if far.get_available_bytes() > 0:
			got.append_array(far.get_partial_data(far.get_available_bytes())[1])
		far.poll()
		await get_tree().process_frame
	assert_eq(got.size(), sent.size(), "every byte arrived before the close")
	assert_true(got == sent, "in order")
	assert_eq(proxy.connection_count(), 0, "the link is gone")
	far = null
	listener.stop()


## The data sent before a close takes the latency once, and so does the close: neither is instant, nor adds to the other.
func test_a_close_takes_the_latency_once() -> void:
	var listener := TCPServer.new()
	assert_eq(listener.listen(0, "127.0.0.1"), OK)
	assert_eq(proxy.start(listener.get_local_port()), OK)
	proxy.latency = 0.6
	for sends: bool in [false, true]:
		var near := StreamPeerTCP.new()
		near.connect_to_host("127.0.0.1", proxy.port)
		assert_true(await wait_until(func() -> bool: return listener.is_connection_available(), 5.0))
		var far := listener.take_connection()
		near.poll()
		if sends:
			near.put_data([1, 2, 3])
		near.disconnect_from_host()
		var started := Time.get_ticks_msec()
		assert_true(await wait_until(func() -> bool:
			if far.get_available_bytes() > 0:
				far.get_partial_data(far.get_available_bytes())
			far.poll()
			return far.get_status() != StreamPeerTCP.STATUS_CONNECTED, 5.0), "the close arrives")
		var took := Time.get_ticks_msec() - started
		assert_between(took, 580, 1100, "a close takes 600 ms %s: %d ms" % ["after data" if sends else "alone", took])
	listener.stop()


func test_a_port_in_use_and_a_dead_server_are_told() -> void:
	var taken := TCPServer.new()
	taken.listen(0, "127.0.0.1")
	assert_eq(proxy.start(1, taken.get_local_port()), ERR_ALREADY_IN_USE)
	taken.stop()
	assert_eq(proxy.start(free_port()), OK)          # nothing listens there
	var near := StreamPeerTCP.new()
	near.connect_to_host("127.0.0.1", proxy.port)
	assert_true(await wait_until(func() -> bool:
		near.poll()
		return near.get_status() != StreamPeerTCP.STATUS_CONNECTED and near.get_status() != StreamPeerTCP.STATUS_CONNECTING, 5.0),
		"a client is closed when the server behind the relay is not there")
