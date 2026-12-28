# A voting game in rooms: the server owns every room, a turn ends when all have voted or its time is up, and after every
# change each player gets the whole room as they may see it. A seat belongs to a token, so a player who drops comes back
# to it. Everything is reliable, over WebSocket. It follows the multiplayer skill's rooms.md, but leaves out the
# auth_callback, TLS, rate limits, saving the token to disk and giving up the seat of a player who stays away while the
# others play on.
# --naive-send plants the bug the soak must find: it sends to a room's players without asking whether the socket is open.
# --relay leaves SceneMultiplayer.server_relay on, the default, with the same errors from the engine's own notices.
# --lose-seats plants another: the server forgets which token has which seat, and a returning player finds the room full.
extends Node

signal snapshot_received(room: Dictionary)
signal seated(token: String)
signal refused(reason: String)

const MAX_ROOMS := 50
const MAX_SEATS := 4
const TURN_SECONDS := 2.0
const EMPTY_ROOM_SECONDS := 60.0
const HEARTBEAT_SECONDS := 10.0

var rooms := {}          # server: code -> { turn, left, empty_for, votes: { seat: choice }, seats: [{ token, peer, score }] }
var _naive := "--naive-send" in OS.get_cmdline_user_args()
var _lose_seats := "--lose-seats" in OS.get_cmdline_user_args()
var _relay := "--relay" in OS.get_cmdline_user_args()


func host(port: int) -> Error:
	var peer := WebSocketMultiplayerPeer.new()
	var err := peer.create_server(port)
	if err == OK:
		# Players never talk to each other, and the relay has the engine itself send to closing sockets when several leave.
		(multiplayer as SceneMultiplayer).server_relay = _relay
		multiplayer.multiplayer_peer = peer
		multiplayer.peer_disconnected.connect(_on_peer_left)
		multiplayer.peer_connected.connect(func(id: int) -> void: peer.get_peer(id).heartbeat_interval = HEARTBEAT_SECONDS)
	return err


func join(url: String) -> Error:
	var peer := WebSocketMultiplayerPeer.new()
	var err := peer.create_client(url)
	if err == OK:
		multiplayer.multiplayer_peer = peer
		# Once, for whichever attempt succeeds: join() is called again after a refused one.
		if not multiplayer.connected_to_server.is_connected(_on_joined):
			multiplayer.connected_to_server.connect(_on_joined)
	return err


func _on_joined() -> void:
	(multiplayer.multiplayer_peer as WebSocketMultiplayerPeer).get_peer(1).heartbeat_interval = HEARTBEAT_SECONDS


func _process(delta: float) -> void:
	for code: String in rooms.keys():
		var room: Dictionary = rooms[code]
		room.empty_for = 0.0 if room.seats.any(func(s: Dictionary) -> bool: return s.peer != 0) else room.empty_for + delta
		if room.empty_for > EMPTY_ROOM_SECONDS:
			rooms.erase(code)
			continue
		room.left -= delta
		if room.left <= 0:
			_end_turn(room)


## With the token of a seat in the room, back to that seat; with "", a new seat and its token.
@rpc("any_peer", "reliable")
func enter(code: String, token: String) -> void:
	var peer := multiplayer.get_remote_sender_id()
	for other: Dictionary in rooms.values():
		if other.seats.any(func(s: Dictionary) -> bool: return s.peer == peer):
			refuse.rpc_id(peer, "you have a seat")
			return
	if not rooms.has(code):
		if token != "":
			refuse.rpc_id(peer, "no seat for that token")
			return
		if rooms.size() >= MAX_ROOMS:
			refuse.rpc_id(peer, "no room for another room")
			return
		rooms[code] = {"turn": 1, "left": TURN_SECONDS, "empty_for": 0.0, "votes": {}, "seats": []}
	var room: Dictionary = rooms[code]
	for seat: Dictionary in room.seats:
		if token != "" and seat.token == token and not _lose_seats:
			if seat.peer != peer and _is_open(seat.peer):
				_replace(seat.peer)
			seat.peer = peer
			_send(room)
			return
	if token != "" or room.seats.size() >= MAX_SEATS:
		if not _lose_seats:      # the planted bug is silent, as such a bug would be: only the bot can notice
			refuse.rpc_id(peer, "no seat for that token" if token != "" else "the room is full")
		return
	var made := Crypto.new().generate_random_bytes(16).hex_encode()
	room.seats.append({"token": made, "peer": peer, "score": 0})
	seat_token.rpc_id(peer, made)
	_send(room)


## The new connection wins. The old one is told, so that it does not come back and evict the new one in turn; it is closed
## a second later, because a message sent right before disconnect_peer does not arrive.
func _replace(old: int) -> void:
	refuse.rpc_id(old, "replaced")
	await get_tree().create_timer(1.0).timeout
	if _is_open(old):
		(multiplayer as SceneMultiplayer).disconnect_peer(old)


## The turn comes with the vote, so one that was on its way when the turn ended is not counted for the next.
@rpc("any_peer", "reliable")
func vote(turn: int, choice: int) -> void:
	var peer := multiplayer.get_remote_sender_id()
	for room: Dictionary in rooms.values():
		for i: int in room.seats.size():
			if room.seats[i].peer == peer:
				if turn == room.turn and choice in [0, 1, 2]:
					room.votes[i] = choice
					if room.votes.size() == room.seats.size():
						_end_turn(room)
				else:
					_send(room)      # refused: the player's screen corrects itself
				return


@rpc("authority", "reliable")
func seat_token(token: String) -> void:
	seated.emit(token)


@rpc("authority", "reliable")
func refuse(reason: String) -> void:
	refused.emit(reason)


@rpc("authority", "reliable")
func snapshot(room: Dictionary) -> void:
	snapshot_received.emit(room)


func _end_turn(room: Dictionary) -> void:
	for seat: int in room.votes:
		room.seats[seat].score += 1
	room.turn += 1
	room.left = TURN_SECONDS
	room.votes = {}
	_send(room)


func _on_peer_left(peer: int) -> void:
	for room: Dictionary in rooms.values():
		for seat: Dictionary in room.seats:
			if seat.peer == peer:
				seat.peer = 0
				_send(room)


func _send(room: Dictionary) -> void:
	for i: int in room.seats.size():
		var peer: int = room.seats[i].peer
		if peer != 0 and (_naive or _is_open(peer)):
			var scores: Array = room.seats.map(func(s: Dictionary) -> int: return s.score)
			snapshot.rpc_id(peer, {"turn": room.turn, "left": room.left, "seat": i, "scores": scores, "voted": room.votes.keys()})


func _is_open(peer: int) -> bool:
	if peer not in multiplayer.get_peers():
		return false
	var socket := (multiplayer.multiplayer_peer as WebSocketMultiplayerPeer).get_peer(peer)
	return socket != null and socket.get_ready_state() == WebSocketPeer.STATE_OPEN
