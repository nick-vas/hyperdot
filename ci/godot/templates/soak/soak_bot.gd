# A bot for `hyperdot.ps1 soak`: the part every game writes again (the flags, the printed lines, joining, leaving and
# coming back, the clean stop), so a game adds only how it hosts, how it joins and what a player does.
#
#   1. Copy this file to res://tools/soak/soak_bot.gd and write the game's bot beside it:
#
#        extends "res://tools/soak/soak_bot.gd"
#        func _host(port: int) -> Error: return Net.host(port)
#        func _join(port: int) -> Error: return Net.join("ws://127.0.0.1:%d" % port)
#        func _act() -> void: Net.vote.rpc_id(1, rng.randi_range(0, 3))
#
#      A bot with a _ready or _process of its own must call super() in it. Have it fail() when an answer it is owed (the
#      room's state after joining) does not come: a server that ignores a player logs no error.
#
#   2. Start it from the main scene's _ready (or an autoload), before any menu, and return there:
#
#        for arg in OS.get_cmdline_user_args():
#            if arg.begins_with("--soak-role="):
#                add_child(load("res://tools/soak/my_bot.gd").new())
#                return
#
#   3. hyperdot.ps1 soak -Clients 8 -Seconds 600 -MaxGrowthMbPerHour 50 -RequireCleanStop -StopByFile -GameArgs --soak-time-scale=8
#
# Keep res://tools/soak out of exports (the preset's exclude filter); the check above then finds no file to load, so guard
# it with ResourceLoader.exists if the exported game may be started with these flags.
#
# Flags of its own, passed with -GameArgs (the kit's are --soak-role, --soak-port, --soak-id and --soak-stop-file):
#   --soak-time-scale=<n>   Engine.time_scale in the server and the bots, so a run covers n times the matches. It speeds
#                           up _process's delta, timers and tweens, not what the game times by Time.get_ticks_msec().
#   --soak-rejoin=<s>       every bot drops its connection at the same moment, every s seconds, and joins again (default
#                           20; 0: never). Several players leaving at once is where servers send to sockets that are closing.
extends Node

## Real seconds a bot has to join before the run fails.
const JOIN_SECONDS := 15.0
const METRIC_SECONDS := 5.0

## This bot's random numbers, seeded by its number, so it makes the same choices every run.
var rng := RandomNumberGenerator.new()
## 1 for the first client, 2 for the second; 0 on the server.
var bot_id := 0
## Game seconds between two calls of _act, on average.
var act_seconds := 0.5
var time_scale := 1.0

var _role := ""
var _port := 0
var _stop_file := ""
var _rejoin_seconds := 20.0
var _joined := false
var _joins := 0
var _actions := 0
var _next_act := 0.0
var _next_metric := 0
var _join_deadline := 0
var _retry_at := 0
var _rejoin_round := 0
var _stopping := false


# --- The game's part: override these ----------------------------------------------------------------------------------

## Server: start listening on this port, as the game's dedicated server does.
func _host(_port_number: int) -> Error:
	return ERR_UNAVAILABLE


## Client: start connecting to 127.0.0.1 on this port, as the game's client does. Called again after each drop.
func _join(_port_number: int) -> Error:
	return ERR_UNAVAILABLE


## Client: do one thing a player does (vote, draw, start a round). Called about every act_seconds while joined.
func _act() -> void:
	pass


## Client: the connection is up and act may start. A game with rooms joins one here.
func _on_joined() -> void:
	pass


## Either: the game's own numbers (rooms, open connections), printed as [soak] metric every 5 s.
func _metrics() -> Dictionary:
	return {}


## Server: finish and save what a deploy must not lose; the server quits with 0 when this returns. May await.
func _drain() -> void:
	pass


## Anything the game finds wrong (a board that differs, a seat that was lost) fails the run through this.
func fail(reason: String) -> void:
	print("[soak] fail %s" % reason)


# --- The contract with soak -------------------------------------------------------------------------------------------

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for arg in OS.get_cmdline_user_args():
		var value := arg.get_slice("=", 1)
		match arg.get_slice("=", 0):
			"--soak-role": _role = value
			"--soak-port": _port = int(value)
			"--soak-id": bot_id = int(value)
			"--soak-stop-file": _stop_file = arg.trim_prefix("--soak-stop-file=")
			"--soak-time-scale": time_scale = maxf(float(value), 0.01)
			"--soak-rejoin": _rejoin_seconds = float(value)
			"--soak-players":
				if _has_role("client") and int(value) != 1:
					fail("this bot plays one player per process, not %s: leave out -PlayersPerClient" % value)
	Engine.time_scale = time_scale
	rng.seed = bot_id
	_next_metric = Time.get_ticks_msec() + int(METRIC_SECONDS * 1000)
	if _role == "server":
		var err := _host(_port)
		if err != OK:
			fail("the server could not listen on %d: %s" % [_port, error_string(err)])
			return
		print("[soak] ready")
	elif _role == "client":
		_rejoin_round = _current_round()
		multiplayer.connected_to_server.connect(_on_connected)
		multiplayer.connection_failed.connect(_on_refused)
		multiplayer.server_disconnected.connect(_on_server_lost)
		_start_joining()


func _has_role(role: String) -> bool:
	return "--soak-role=%s" % role in OS.get_cmdline_user_args()


func _process(delta: float) -> void:
	var now := Time.get_ticks_msec()
	if now >= _next_metric:
		_next_metric = now + int(METRIC_SECONDS * 1000)
		_print_metrics()
	if _role == "server":
		if not _stopping and _stop_file != "" and FileAccess.file_exists(_stop_file):
			_stopping = true
			await _drain()
			get_tree().quit(0)
	elif _role == "client":
		if not _joined:
			if _join_deadline > 0 and now > _join_deadline:
				_join_deadline = 0
				fail("bot %d did not join within %d s" % [bot_id, int(JOIN_SECONDS)])
			elif _join_deadline > 0 and _retry_at > 0 and now > _retry_at:
				_connect_to_server()
			return
		if _rejoin_seconds > 0 and _current_round() != _rejoin_round:
			_rejoin_round = _current_round()
			_joined = false
			multiplayer.multiplayer_peer.close()
			multiplayer.multiplayer_peer = null
			_start_joining()
			return
		_next_act -= delta
		if _next_act <= 0:
			_next_act = act_seconds * rng.randf_range(0.5, 1.5)
			_actions += 1
			_act()


## The same for every bot on this machine at one moment, so they all drop together.
func _current_round() -> int:
	return int(Time.get_unix_time_from_system() / _rejoin_seconds) if _rejoin_seconds > 0 else 0


func _start_joining() -> void:
	_join_deadline = Time.get_ticks_msec() + int(JOIN_SECONDS * 1000)
	_connect_to_server()


func _connect_to_server() -> void:
	_retry_at = 0
	var err := _join(_port)
	if err != OK:
		_join_deadline = 0
		fail("bot %d could not start to connect: %s" % [bot_id, error_string(err)])


## Refused: the server may still be starting, so try again until the deadline.
func _on_refused() -> void:
	_retry_at = Time.get_ticks_msec() + 500


func _on_connected() -> void:
	_joined = true
	_joins += 1
	if _joins == 1:
		print("[soak] ready")
	_on_joined()


func _on_server_lost() -> void:
	if _joined:
		_joined = false
		fail("bot %d lost the server" % bot_id)


func _print_metrics() -> void:
	var metrics := _metrics()
	metrics["objects"] = Performance.get_monitor(Performance.OBJECT_COUNT)
	metrics["nodes"] = Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	metrics["orphan_nodes"] = Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	if _role == "client":
		metrics["joins"] = _joins
		metrics["actions"] = _actions
	for key: String in metrics:
		print("[soak] metric %s %s" % [key, metrics[key]])
