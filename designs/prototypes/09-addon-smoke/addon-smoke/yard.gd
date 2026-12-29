extends Node
func _ready() -> void:
	for missing in [false, true]:
		var registry: Resource = load("res://addons/yard/registry.gd").new()
		var names: Dictionary[StringName, StringName] = {}
		var uids: Dictionary[StringName, StringName] = {}
		for i in 20:
			var path := "res://%s%d.tres" % ["m" if missing else "e", i]
			var uid := (910000 if missing else 900000) + i
			ResourceSaver.save(Gradient.new(), path)
			if not ResourceUID.has_id(uid): ResourceUID.add_id(uid, path)
			names[StringName(ResourceUID.id_to_text(uid))] = StringName("e%d" % i)
			uids[StringName("e%d" % i)] = StringName(ResourceUID.id_to_text(uid))
		registry._uids_to_string_ids = names
		registry._string_ids_to_uids = uids
		if missing: DirAccess.remove_absolute(ProjectSettings.globalize_path("res://m7.tres"))
		var tracker: Object = registry.load_all_threaded_request()
		for frame in 120:
			if tracker.progress >= 1.0: break
			await get_tree().process_frame
		if tracker.progress >= 1.0: print("[smoke] ok %s: progress reaches 1" % ("one file missing" if missing else "20 entries"))
		elif missing: print("[smoke] fault progress-stops-on-a-missing-file")
		else: print("[smoke] fail 20 entries: progress stops at %.2f" % tracker.progress)
	print("[smoke] done")
	get_tree().quit()
