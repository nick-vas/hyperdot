# A voting game in rooms: the server owns every room, a turn ends when all have voted or its time is up, and after every
# change each player gets the whole room as they may see it. A seat belongs to a token, so a player who drops comes back
# to it. Everything is reliable, over WebSocket. The rules it follows are the multiplayer skill's rooms.md.
# --naive-send plants the bug the soak must find: it sends to a room's players without asking whether the socket is open.
# --relay leaves SceneMultiplayer.server_relay on, the default, with the same errors from the engine's own notices.
extends Node

signal snapshot_received(room: Dictionary)

const MAX_ROOMS := 50
const MAX_SEATS := 4
const TURN_SECONDS := 2.0

var rooms := {}          # server: code -> { turn, left, votes: { seat: choice }, seats: [{ token, peer, score }] }
var _naive := "--naive-send" in OS.get_cmdline_user_args()
var _relay := "--relay" in OS.get_cmdline_user_args()


func host(port: int) -> Error:
	var peer := WebSocketMultiplayerPeer.new()
	var err := peer.create_server(port)
	if err == OK:
		# Players never talk to each other, and the relay has the engine itself send to closing sockets when several leave.
		(multiplayer as SceneMultiplayer).server_relay = _relay
		multiplayer.multiplayer_peer = peer
		multiplayer.peer_disconnected.connect(_on_peer_left)
	return err


func join(url: String) -> Error:
	var peer := WebSocketMultiplayerPeer.new()
	var err := peer.create_client(url)
	if err == OK:
		multiplayer.multiplayer_peer = peer
	return err


func _process(delta: float) -> void:
	for code: String in rooms:
		var room: Dictionary = rooms[code]
		room.left -= delta
		if room.left <= 0:
			_end_turn(room)


@rpc("any_peer", "reliable")
func enter(code: String, token: String) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if not rooms.has(code):
		if rooms.size() >= MAX_ROOMS:
			return
		rooms[code] = {"turn": 1, "left": TURN_SECONDS, "votes": {}, "seats": []}
	var room: Dictionary = rooms[code]
	for seat: Dictionary in room.seats:
		if seat.token == token:
			seat.peer = peer
			_send(room)
			return
	if room.seats.size() < MAX_SEATS:
		room.seats.append({"token": token, "peer": peer, "score": 0})
		_send(room)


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
				return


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
			snapshot.rpc_id(peer, {"turn": room.turn, "seat": i, "scores": scores, "voted": room.votes.keys()})


func _is_open(peer: int) -> bool:
	if peer not in multiplayer.get_peers():
		return false
	var socket := (multiplayer.multiplayer_peer as WebSocketMultiplayerPeer).get_peer(peer)
	return socket != null and socket.get_ready_state() == WebSocketPeer.STATE_OPEN
