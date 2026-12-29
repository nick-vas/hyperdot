extends SceneTree
# What the engine does, for tests/Test-EngineClaims.ps1: each fact the kit's skills, docs and doctor state about Godot,
# read from the running engine and printed as one JSON line after CLAIMS:. The warning a fact depends on (an unnamed
# blend point) goes to the log between BLEND-START and BLEND-END, where the test reads it.


# Milliseconds a loopback ENet server takes to receive 2 MB sent reliably by one client, or -1. With a channel count,
# Godot 4.7 and older pass that count as the server's incoming bandwidth limit, and the same 2 MB took about 9.5 times
# longer on 4.7.2 (about 1.9 s against 0.2 s); 4.8.0 passes it as the channel limit, and both take about 0.2 s.
func _enet_ms(port: int, channels: int) -> int:
	var server := ENetMultiplayerPeer.new()
	if server.create_server(port, 8, channels) != OK:
		return -1
	var client := ENetMultiplayerPeer.new()
	if client.create_client("127.0.0.1", port, channels) != OK:
		server.close()
		return -1
	var total := 0
	var sent := false
	var start := 0
	var deadline := Time.get_ticks_msec() + 15000
	while total < 2000000 and Time.get_ticks_msec() < deadline:
		server.poll()
		client.poll()
		if not sent and client.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
			client.set_target_peer(1)
			client.transfer_mode = MultiplayerPeer.TRANSFER_MODE_RELIABLE
			var chunk := PackedByteArray()
			chunk.resize(1000)
			start = Time.get_ticks_msec()
			for i in 2000:
				client.put_packet(chunk)
			sent = true
		while server.get_available_packet_count() > 0:
			total += server.get_packet().size()
		OS.delay_msec(1)
	var elapsed := Time.get_ticks_msec() - start if total >= 2000000 else -1
	client.close()
	server.close()
	return elapsed


func _init() -> void:
	var facts := {}
	facts["version"] = Engine.get_version_info().string
	# A setting the engine does not know reverts to null, which the test refuses: a rename cannot pass as "off".
	for setting in ["physics/common/physics_interpolation", "audio/general/text_to_speech", "accessibility/general/accessibility_support", "display/window/size/enable_toggle_fullscreen_shortcut"]:
		facts[setting] = ProjectSettings.property_get_revert(setting) if ProjectSettings.has_setting(setting) else null
	facts["device_id_keyboard"] = InputEvent.DEVICE_ID_KEYBOARD
	facts["device_id_mouse"] = InputEvent.DEVICE_ID_MOUSE
	facts["key_event_device"] = InputEventKey.new().device
	# Per action: whether it exists, its key events and its gamepad events.
	for action in ["ui_accept", "ui_cancel", "ui_toggle_fullscreen"]:
		var keys := 0
		var pad := 0
		if InputMap.has_action(action):
			for event in InputMap.action_get_events(action):
				if event is InputEventKey:
					keys += 1
				elif event is InputEventJoypadButton or event is InputEventJoypadMotion:
					pad += 1
		facts[action] = {"exists": InputMap.has_action(action), "keys": keys, "pad": pad}
	# Every action of a project that has none of its own, without the .macos variants kept beside them.
	facts["builtin_actions"] = InputMap.get_actions().filter(func(action: StringName) -> bool: return not "." in action)
	var thermal := []
	for name in ClassDB.get_class_list():
		for method in ClassDB.class_get_method_list(name, true):
			if "thermal" in String(method.name).to_lower():
				thermal.append("%s.%s" % [name, method.name])
	facts["thermal_methods"] = thermal
	# Whether the engine still calls a GDScript Node3D's _enter_world/_exit_world (4.7 does, 4.8 removed them): a script
	# that overrides both is added to the tree and removed again, and counts the calls. The root enters the tree only
	# after _init, so this waits a frame first (in _init, 4.7.2 calls neither).
	await process_frame
	var script := GDScript.new()
	script.source_code = "extends Node3D\nvar calls := 0\nfunc _enter_world():\n\tcalls += 1\nfunc _exit_world():\n\tcalls += 1\n"
	script.reload()
	var node := Node3D.new()
	node.set_script(script)
	root.add_child(node)
	root.remove_child(node)
	facts["world_callback_calls"] = node.get("calls")
	# The same node with _notification instead, the fix the kit gives: it must see both notifications.
	var fixed := GDScript.new()
	fixed.source_code = "extends Node3D\nvar calls := 0\nfunc _notification(what):\n\tif what == NOTIFICATION_ENTER_WORLD or what == NOTIFICATION_EXIT_WORLD:\n\t\tcalls += 1\n"
	fixed.reload()
	var other := Node3D.new()
	other.set_script(fixed)
	root.add_child(other)
	root.remove_child(other)
	facts["world_notification_calls"] = other.get("calls")
	other.free()
	node.free()
	var port := 20000 + randi() % 20000
	facts["enet_ms_no_channels"] = _enet_ms(port, 0)
	facts["enet_ms_three_channels"] = _enet_ms(port + 1, 3)
	print("BLEND-START")
	AnimationNodeBlendSpace1D.new().add_blend_point(AnimationNodeAnimation.new(), 0.0)
	print("BLEND-END")
	print("CLAIMS:" + JSON.stringify(facts))
	quit()
