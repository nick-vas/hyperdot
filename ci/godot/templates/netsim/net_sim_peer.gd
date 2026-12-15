# One game's end of a NetSim network: SceneMultiplayer sends and reads through it. Copy it into the game's test folder
# with net_sim.gd; tests never use it directly (NetSim.add_host and NetSim.join make one per branch).
class_name NetSimPeer
extends MultiplayerPeerExtension

var sim: NetSim
var id := 0
## The branch of the scene tree this peer's game runs in, and its SceneMultiplayer.
var branch: Node
var api: SceneMultiplayer
## The frame its SceneMultiplayer had the host (a client) or started (the host); -1 before that.
var joined_frame := -1
## A client: the frame it left or lost the host; -1 while it is connected. The host keeps -1 (it closes, it does not leave).
var left_frame := -1
var paused_until := 0.0

var inbox: Array = []           # [from, data, mode, channel]
var connected := {}             # remote id -> true
var status := MultiplayerPeer.CONNECTION_DISCONNECTED
var _target := 0
var _mode := MultiplayerPeer.TRANSFER_MODE_RELIABLE
var _channel := 0
var _events: Array = []         # ["connect" | "disconnect", remote id], applied on the next poll


func _init(peer_id: int) -> void:
	id = peer_id
	status = MultiplayerPeer.CONNECTION_CONNECTED if id == 1 else MultiplayerPeer.CONNECTION_CONNECTING


func is_paused() -> bool:
	return sim != null and paused_until > sim.now


## Called by NetSim when a connection or a disconnection reaches this end.
func queue_event(kind: String, remote: int) -> void:
	_events.append([kind, remote])


func _poll() -> void:
	var events := _events
	_events = []
	for event: Array in events:
		var remote: int = event[1]
		if event[0] == "connect":
			if status == MultiplayerPeer.CONNECTION_DISCONNECTED:
				continue
			connected[remote] = true
			status = MultiplayerPeer.CONNECTION_CONNECTED
			peer_connected.emit(remote)
		elif connected.has(remote):
			connected.erase(remote)
			inbox = inbox.filter(func(p: Array) -> bool: return p[0] != remote)
			peer_disconnected.emit(remote)
			if id != 1 and remote == 1:
				# A client without its host is disconnected: SceneMultiplayer then emits server_disconnected.
				status = MultiplayerPeer.CONNECTION_DISCONNECTED
				inbox.clear()


func _get_available_packet_count() -> int:
	return inbox.size()


func _get_packet_script() -> PackedByteArray:
	return inbox.pop_front()[1]


func _get_packet_peer() -> int:
	return inbox[0][0]


func _get_packet_mode() -> MultiplayerPeer.TransferMode:
	return inbox[0][2]


func _get_packet_channel() -> int:
	return inbox[0][3]


func _put_packet_script(buffer: PackedByteArray) -> Error:
	if status != MultiplayerPeer.CONNECTION_CONNECTED or sim == null:
		return ERR_UNCONFIGURED
	for remote: int in connected:
		if _target == 0 or _target == remote or (_target < 0 and -_target != remote):
			sim.send_packet(self, remote, buffer, _mode, _channel)
	return OK


func _set_target_peer(peer: int) -> void:
	_target = peer


func _set_transfer_mode(mode: MultiplayerPeer.TransferMode) -> void:
	_mode = mode


func _get_transfer_mode() -> MultiplayerPeer.TransferMode:
	return _mode


func _set_transfer_channel(channel: int) -> void:
	_channel = channel


func _get_transfer_channel() -> int:
	return _channel


func _get_unique_id() -> int:
	return id


func _is_server() -> bool:
	return id == 1


func _is_server_relay_supported() -> bool:
	return true


func _get_connection_status() -> MultiplayerPeer.ConnectionStatus:
	return status


func _get_max_packet_size() -> int:
	return 1 << 24


func _close() -> void:
	if status == MultiplayerPeer.CONNECTION_DISCONNECTED:
		return
	status = MultiplayerPeer.CONNECTION_DISCONNECTED
	if sim != null:
		for remote: int in connected:
			sim.notify_disconnect(id, remote)
	connected.clear()
	inbox.clear()
	_events.clear()


func _disconnect_peer(peer: int, force: bool) -> void:
	# SceneMultiplayer.disconnect_peer has already forgotten the peer and emitted nothing; the other end finds out a
	# latency later (at once with force, as ENet's disconnect_now).
	if not connected.has(peer):
		return
	connected.erase(peer)
	inbox = inbox.filter(func(p: Array) -> bool: return p[0] != peer)
	if sim != null:
		sim.notify_disconnect(id, peer, force)


func _is_refusing_new_connections() -> bool:
	return false


func _set_refuse_new_connections(_enable: bool) -> void:
	pass
