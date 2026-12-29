extends "res://smoke_base.gd"


func run() -> void:
	# Never the same path in both: Godot would answer from its cache.
	for missing: bool in [false, true]:
		var registry := _registry("m" if missing else "e", 910000 if missing else 900000)
		if missing:
			DirAccess.remove_absolute(ProjectSettings.globalize_path("res://m7.tres"))
		var tracker: Object = registry.load_all_threaded_request()
		for frame in 120:
			if tracker.progress >= 1.0:
				break
			await get_tree().process_frame
		if missing:
			fault(tracker.progress < 1.0, "progress-stops-on-a-missing-file")
		else:
			check(tracker.progress >= 1.0, "20 entries: progress reaches 1")
	var broken := _registry("j", 920000)
	DirAccess.remove_absolute(ProjectSettings.globalize_path("res://j7.tres"))
	var loader: Node = load("res://joins/registry_loader.gd").new()
	add_child(loader)
	var got := []
	var shares: Array[float] = []
	loader.progressed.connect(func(share: float) -> void: shares.append(share))
	loader.finished.connect(func(resources: Dictionary, failed: Array[StringName]) -> void: got.append_array([resources, failed]))
	loader.start(broken)
	for frame in 120:
		if not got.is_empty():
			break
		await get_tree().process_frame
	check(got.size() == 2 and got[1] == ([&"j7"] as Array[StringName]) and got[0].has(&"j3"), "with registry_loader.gd loading ends and names the missing entry")
	check(not shares.is_empty() and shares[-1] == 1.0, "and its progress reaches 1")


func _registry(prefix: String, first: int) -> Resource:
	var registry: Resource = load("res://addons/yard/registry.gd").new()
	var names: Dictionary[StringName, StringName] = {}
	var uids: Dictionary[StringName, StringName] = {}
	for i in 20:
		var path := "res://%s%d.tres" % [prefix, i]
		var uid := first + i
		ResourceSaver.save(Gradient.new(), path)
		if not ResourceUID.has_id(uid):
			ResourceUID.add_id(uid, path)
		names[StringName(ResourceUID.id_to_text(uid))] = StringName("%s%d" % [prefix, i])
		uids[StringName("%s%d" % [prefix, i])] = StringName(ResourceUID.id_to_text(uid))
	registry._uids_to_string_ids = names
	registry._string_ids_to_uids = uids
	return registry
