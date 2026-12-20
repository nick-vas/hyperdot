extends SceneTree
# What the engine does, for tests/Test-EngineClaims.ps1: each fact the kit's skills, docs and doctor state about Godot,
# read from the running engine and printed as one JSON line after CLAIMS:. The warning a fact depends on (an unnamed
# blend point) goes to the log between BLEND-START and BLEND-END, where the test reads it.


func _enet_bytes(port: int, channels: int) -> int:
	var server := ENetMultiplayerPeer.new()
	if server.create_server(port, 8, channels) != OK:
		return -1
	var client := ENetMultiplayerPeer.new()
	client.create_client("127.0.0.1", port, channels)
	var total := 0
	var sent := false
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < 3000 and total < 200000:
		server.poll()
		client.poll()
		if not sent and client.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
			client.set_target_peer(1)
			client.transfer_mode = MultiplayerPeer.TRANSFER_MODE_RELIABLE
			var chunk := PackedByteArray()
			chunk.resize(1000)
			for i in 200:
				client.put_packet(chunk)
			sent = true
		while server.get_available_packet_count() > 0:
			total += server.get_packet().size()
		OS.delay_msec(5)
	client.close()
	server.close()
	return total


func _init() -> void:
	var facts := {}
	facts["version"] = Engine.get_version_info().string
	for setting in ["physics/common/physics_interpolation", "audio/general/text_to_speech", "accessibility/general/accessibility_support"]:
		facts[setting] = ProjectSettings.property_get_revert(setting)
	facts["device_id_keyboard"] = InputEvent.DEVICE_ID_KEYBOARD
	facts["device_id_mouse"] = InputEvent.DEVICE_ID_MOUSE
	facts["key_event_device"] = InputEventKey.new().device
	var pad := 0
	for action in ["ui_accept", "ui_cancel"]:
		for event in InputMap.action_get_events(action):
			if event is InputEventJoypadButton or event is InputEventJoypadMotion:
				pad += 1
	facts["ui_accept_cancel_pad_events"] = pad
	var thermal := []
	for name in ClassDB.get_class_list():
		for method in ClassDB.class_get_method_list(name, true):
			if "thermal" in String(method.name).to_lower():
				thermal.append("%s.%s" % [name, method.name])
	facts["thermal_methods"] = thermal
	var port := 20000 + randi() % 20000
	facts["enet_bytes_no_channels"] = _enet_bytes(port, 0)
	facts["enet_bytes_three_channels"] = _enet_bytes(port + 1, 3)
	print("BLEND-START")
	AnimationNodeBlendSpace1D.new().add_blend_point(AnimationNodeAnimation.new(), 0.0)
	print("BLEND-END")
	print("CLAIMS:" + JSON.stringify(facts))
	quit()
