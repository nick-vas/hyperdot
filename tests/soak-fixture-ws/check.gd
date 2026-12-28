# What the soak cannot see of the rooms game, on real sockets in one process: heartbeats on both ends (after a refused first
# attempt too), a seat taken over by a new connection, what is refused, and an empty room freed. Test-Soak.ps1 runs it as
# `godot --headless --path . -s res://check.gd`; it prints one "FAIL ..." line per failed check, then "checked <n>".
extends SceneTree

var _server: Node
var _checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var port := _free_port()
	_server = _peer("Server")
	_check(_server.host(port) == OK, "the server listens")
	var url := "ws://127.0.0.1:%d" % port

	var one := _peer("One")
	one.join("ws://127.0.0.1:%d" % _free_port())      # nobody there
	await _until(func() -> bool: return one.multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED)
	await _connect(one, url)
	_check(_socket(one, 1).heartbeat_interval > 0, "the client has a heartbeat after a refused attempt")
	var id: int = one.multiplayer.get_unique_id()
	_check(_socket(_server, id).heartbeat_interval > 0, "the server has a heartbeat for it")

	one.enter.rpc_id(1, "A", "made-up")
	await _until(func() -> bool: return one.get_meta("refused") != "")
	_check(one.get_meta("refused") == "no seat for that token", "a wrong token is refused: %s" % one.get_meta("refused"))
	_check(_server.rooms.is_empty(), "and makes no room")
	one.set_meta("refused", "")
	one.enter.rpc_id(1, "A", "")
	await _until(func() -> bool: return not one.get_meta("room").is_empty())
	_check(one.get_meta("token").length() == 32 and one.get_meta("room").get("seat") == 0, "a new player gets a seat and its token")
	one.enter.rpc_id(1, "A", "")
	await _until(func() -> bool: return one.get_meta("refused") != "")
	_check(one.get_meta("refused") == "you have a seat" and _server.rooms["A"].seats.size() == 1, "one connection takes one seat")
	one.set_meta("refused", "")

	var two := _peer("Two")
	await _connect(two, url)
	two.enter.rpc_id(1, "A", one.get_meta("token"))
	await _until(func() -> bool: return not two.get_meta("room").is_empty())
	_check(two.get_meta("room").get("seat") == 0 and _server.rooms["A"].seats.size() == 1, "the token moves the seat to the new connection")
	await _until(func() -> bool: return id not in _server.multiplayer.get_peers())
	_check(id not in _server.multiplayer.get_peers(), "the old connection is closed")
	await _until(func() -> bool: return one.get_meta("refused") != "")
	_check(one.get_meta("refused") == "replaced", "and was told why")

	two.multiplayer.multiplayer_peer.close()
	await _until(func() -> bool: return _server.multiplayer.get_peers().is_empty())
	_check(_server.rooms.size() == 1, "an empty room waits for its players")
	_server._process(_server.EMPTY_ROOM_SECONDS + 1.0)
	_check(_server.rooms.is_empty(), "then it is freed")
	print("checked %d" % _checks)
	quit()


## A copy of the game's Net under a branch with a multiplayer of its own; what it hears is kept in its meta.
func _peer(branch_name: String) -> Node:
	var branch := Node.new()
	branch.name = branch_name
	root.add_child(branch)
	set_multiplayer(SceneMultiplayer.new(), branch.get_path())
	var net: Node = load("res://net.gd").new()
	net.name = "Net"
	branch.add_child(net)
	net.set_meta("room", {})
	net.set_meta("token", "")
	net.set_meta("refused", "")
	net.snapshot_received.connect(func(room: Dictionary) -> void: net.set_meta("room", room))
	net.seated.connect(func(token: String) -> void: net.set_meta("token", token))
	net.refused.connect(func(reason: String) -> void: net.set_meta("refused", reason))
	return net


func _connect(net: Node, url: String) -> void:
	net.join(url)
	await _until(func() -> bool: return 1 in net.multiplayer.get_peers())
	await _until(func() -> bool: return net.multiplayer.get_unique_id() in _server.multiplayer.get_peers())


func _socket(net: Node, id: int) -> WebSocketPeer:
	return (net.multiplayer.multiplayer_peer as WebSocketMultiplayerPeer).get_peer(id)


func _until(done: Callable) -> void:
	var deadline := Time.get_ticks_msec() + 5000
	while not done.call() and Time.get_ticks_msec() < deadline:
		await process_frame


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		print("FAIL %s" % what)


func _free_port() -> int:
	var probe := TCPServer.new()
	probe.listen(0, "127.0.0.1")
	var port := probe.get_local_port()
	probe.stop()
	return port
