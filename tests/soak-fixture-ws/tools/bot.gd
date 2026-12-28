# The fixture's bot on the soak_bot.gd template: 4 players a room, votes, and a check that a dropped player gets the same
# seat and score back.
extends "res://tools/soak_bot.gd"

const ANSWER_SECONDS := 5.0

var _room := {}
var _token := ""
var _answer_by := 0      # when the snapshot owed after joining is late; 0: none is owed


func _ready() -> void:
	Net.snapshot_received.connect(_on_snapshot)
	Net.seated.connect(func(token: String) -> void: _token = token)
	Net.refused.connect(func(reason: String) -> void: fail("bot %d was refused: %s" % [bot_id, reason]))
	super()


func _process(delta: float) -> void:
	# Sit out a drop that comes before the seat's token has: without it the bot comes back as a new player, its old seat
	# stays taken, and the room is full for one of the four.
	if _joined and _token == "":
		_rejoin_round = _current_round()
	super(delta)
	if _joined and _answer_by > 0 and Time.get_ticks_msec() > _answer_by:
		_answer_by = 0
		fail("bot %d joined and got no snapshot" % bot_id)


func _host(port: int) -> Error:
	return Net.host(port)


func _join(port: int) -> Error:
	return Net.join("ws://127.0.0.1:%d" % port)


func _on_joined() -> void:
	Net.enter.rpc_id(1, "ROOM%d" % ((bot_id - 1) / Net.MAX_SEATS), _token)
	_answer_by = Time.get_ticks_msec() + int(ANSWER_SECONDS * 1000)


func _act() -> void:
	if not _room.is_empty():
		Net.vote.rpc_id(1, _room.turn, rng.randi_range(0, 2))


func _on_snapshot(room: Dictionary) -> void:
	_answer_by = 0
	if not _room.is_empty():
		if room.seat != _room.seat:
			fail("bot %d had seat %d and got %d" % [bot_id, _room.seat, room.seat])
		if room.turn < _room.turn or room.scores[room.seat] < _room.scores[_room.seat]:
			fail("bot %d's room went back: %s after %s" % [bot_id, room, _room])
	_room = room


func _metrics() -> Dictionary:
	if bot_id == 0:
		return {"rooms": Net.rooms.size(), "connections": multiplayer.get_peers().size()}
	return {"turn": _room.get("turn", 0)}


func _drain() -> void:
	print("drained %d rooms" % Net.rooms.size())
