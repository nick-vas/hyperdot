extends GutTest

# ---- YARD
func _load(registry: Registry) -> Array:
	var loader := RegistryLoader.new()
	add_child_autofree(loader)
	watch_signals(loader)
	loader.start(registry)
	await wait_for_signal(loader.finished, 3.0)
	return get_signal_parameters(loader, "finished") if get_signal_emit_count(loader, "finished") else []

func test_loading_ends_and_names_the_missing_entry() -> void:
	var got: Array = await _load(load("res://test/broken_registry.tres"))
	assert_eq(got.size(), 2, "the loading screen never ended")
	if got.size() == 2:
		assert_eq(got[1], [&"gone"] as Array[StringName])
		assert_eq((got[0].bat as EnemyStats).hp, 10)
	assert_engine_error("Unrecognized UID")
	assert_engine_error("local_path.is_empty()")

func test_every_entry_of_the_registry_loads_and_its_index_is_fresh() -> void:
	var registry: Registry = load("res://data/enemies.tres")
	var id_rule := RegEx.create_from_string("^[a-z0-9_]+$")
	for id in registry.get_all_string_ids():
		assert_not_null(id_rule.search(id), "%s: not a stable id" % id)
		var entry: Resource = registry.load_entry(id)
		assert_not_null(entry, "%s does not load" % id)
		for property in registry.get_indexed_properties():
			assert_has(registry.filter_by_value(property, entry.get_indexed(NodePath(property))), id, "%s: %s changed since the index was built: save the registry in the YARD tab" % [id, property])

# ---- GLoot
func _bag() -> Inventory:
	var bag := Inventory.new()
	bag.name = "Bag"
	bag.protoset = load("res://data/items.json")
	add_child_autofree(bag)
	return bag

func test_an_inventory_survives_a_json_save() -> void:
	var bag := _bag()
	bag.create_and_add_item("coin").set_stack_size(7)
	bag.create_and_add_item("axe").set_property("rune_at", Vector2i(3, 4))
	var text := JSON.stringify(bag.serialize())
	bag.free()
	var other := _bag()
	assert_eq(BagSave.restore(other, JSON.parse_string(text)), [] as Array[String])
	assert_eq(JSON.stringify(other.serialize()), text)
	assert_eq(other.get_items()[0].get_stack_size(), 7)
	assert_eq(other.get_items()[1].get_property("rune_at"), Vector2i(3, 4))
	assert_eq(int(other.get_items()[1].get_property("weight") * 2), 7, "inherited from sword")

func test_a_save_with_an_item_that_is_gone() -> void:
	var bag := _bag()
	bag.create_and_add_item("coin")
	bag.create_and_add_item("sword")
	var text := JSON.stringify(bag.serialize()).replace('"coin"', '"removed_item"')
	bag.free()
	var other := _bag()
	assert_eq(BagSave.restore(other, JSON.parse_string(text)), ["removed_item"] as Array[String])
	assert_eq(other.get_item_count(), 1)
	assert_null(BagSave.restore(other, {"items": [{}, 3]}), "a broken save")
	assert_eq(other.get_item_count(), 0)

func test_only_plain_values_come_out_of_a_save() -> void:
	var bag := _bag()
	for value: Variant in [true, -3, 2.5, 1e-07, "two\nlines, a \"quote\" and a \\", &"name", Vector2(0.5, -1), Vector2i(3, 4), Vector3(1, 2, 3), Vector3i(1, 2, 3), Color(1, 0.5, 0, 1)]:
		bag.clear()
		bag.create_and_add_item("coin").set_property("extra", value)
		assert_eq(BagSave.restore(bag, JSON.parse_string(JSON.stringify(BagSave.save(bag)))), [] as Array[String], str(value))
		assert_eq(bag.get_items()[0].get_property("extra"), value)
	for value: Variant in [[1, 2], {"a": 1}, PackedInt32Array([1]), Rect2(0, 0, 1, 1), INF]:      # harmless, but not plain
		bag.clear()
		bag.create_and_add_item("coin").set_property("extra", value)
		var saved: Dictionary = BagSave.save(bag)
		assert_push_error("a type a save may not hold")
		assert_null(BagSave.restore(bag, saved), str(value))
		assert_eq(bag.get_item_count(), 0)
	bag.create_and_add_item("coin").set_property("extra", 1)
	var text := JSON.stringify(bag.serialize())
	for wrong: Array in [["\"1\"", "\"1 \""], ["\"1\"", "\"one\""], ["\"1\"", "1"], ["\"type\":2", "\"type\":4"], ["\"type\":2", "\"type\":\"int\""]]:
		var changed := text.replace(wrong[0], wrong[1])
		assert_ne(changed, text)
		assert_null(BagSave.restore(_bag(), JSON.parse_string(changed)), changed)

func test_a_picture_comes_from_the_games_own_files() -> void:
	var bag := _bag()
	var item := bag.create_and_add_item("coin")
	item.set_property("image", "res://icons/coin.png")
	assert_eq(BagSave.restore(bag, BagSave.save(bag)), [] as Array[String])
	bag.get_items()[0].set_property("image", "user://coin.png")
	assert_null(BagSave.restore(bag, BagSave.save(bag)))
	assert_push_error("a type a save may not hold")

func test_the_item_list_comes_from_the_game_not_from_the_save() -> void:
	var bag := _bag()
	bag.create_and_add_item("coin").set_stack_size(7)
	var text := JSON.stringify(bag.serialize())
	assert_string_contains(text, "res://data/items.json")
	for path in ["res://data/items_old.json", "res://data/enemies.tres", ""]:      # moved in an update, not a list, empty
		var other := _bag()
		assert_eq(BagSave.restore(other, JSON.parse_string(text.replace("res://data/items.json", path))), [] as Array[String])
		assert_eq(other.protoset.resource_path, "res://data/items.json")
		assert_eq(other.get_items()[0].get_title(), "Coin")
		assert_eq(other.get_items()[0].get_stack_size(), 7)

func test_limits_keep_their_values_but_come_from_the_game() -> void:
	var bag := _bag()
	var grid := GridConstraint.new()
	bag.add_child(grid)
	grid.size = Vector2i(6, 4)
	for id in ["coin", "sword", "axe"]:
		bag.create_and_add_item(id)
	grid.set_item_position(bag.get_items()[1], Vector2i(2, 3))
	grid.set_item_position(bag.get_items()[2], Vector2i(5, 1))
	var saved: Dictionary = JSON.parse_string(JSON.stringify(BagSave.save(bag)).replace('"coin"', '"removed_item"'))
	var plain := _bag()
	assert_eq(BagSave.restore(plain, saved), ["removed_item"] as Array[String])
	assert_null(plain.get_constraint(GridConstraint), "a limit this bag does not have is left out")
	var other := _bag()
	other.add_child(GridConstraint.new())
	assert_eq(BagSave.restore(other, saved), ["removed_item"] as Array[String])
	var back: GridConstraint = other.get_constraint(GridConstraint)
	assert_eq(back.size, Vector2i(6, 4))
	assert_eq(back.get_item_position(other.get_items()[0]), Vector2i(2, 3), "the sword keeps its place without the coin")
	assert_eq(back.get_item_position(other.get_items()[1]), Vector2i(5, 1))
	for kind: String in saved.constraints:
		saved.constraints[kind].data.size = "[1, 2]"
	assert_null(BagSave.restore(other, saved))

func test_a_slot_is_checked_the_same_way() -> void:
	var slot := ItemSlot.new()
	slot.protoset = load("res://data/items.json")
	add_child_autofree(slot)
	assert_true(slot.equip(InventoryItem.new(slot.protoset, "sword")))
	slot.get_item().set_property("level", 3)
	var text := JSON.stringify(slot.serialize())
	assert_eq(BagSave.restore_slot(slot, JSON.parse_string(text)), [] as Array[String])
	assert_eq(slot.get_item().get_property("level"), 3)
	assert_eq(BagSave.restore_slot(slot, JSON.parse_string(text.replace("sword", "removed_item"))), ["removed_item"] as Array[String])
	assert_null(slot.get_item())
	assert_null(BagSave.restore_slot(slot, JSON.parse_string(text.replace('"3"', '"[3]"'))))
	assert_eq(BagSave.restore_slot(slot, {}), [] as Array[String])

func test_what_gloot_does_alone_with_a_removed_item() -> void:
	var bag := _bag()
	bag.create_and_add_item("coin")
	var text := JSON.stringify(bag.serialize()).replace('"coin"', '"removed_item"')
	bag.free()
	var other := _bag()
	assert_true(other.deserialize(JSON.parse_string(text)))
	assert_null(other.get_items()[0].get_prototype())
	assert_engine_error("Derived prototype not found")

# ---- Sound Manager
func _tone() -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	var data := PackedByteArray()
	data.resize(44100)
	wav.data = data
	return wav

func _playing() -> int:
	var n := 0
	for player: AudioStreamPlayer in SoundManager.sound_effects.get_children().filter(func(c: Node) -> bool: return c is AudioStreamPlayer):
		n += int(player.playing)
	return n

func test_thirty_sounds_in_one_frame_all_play() -> void:
	var sfx: Node = preload("res://joins/sfx.gd").new()
	add_child_autofree(sfx)
	for i in 30:
		sfx.play(_tone())
	await wait_process_frames(2)
	assert_eq(_playing(), 30)
	var same := _tone()
	assert_not_null(sfx.play(same))
	assert_null(sfx.play(same), "the same sound twice in a frame is one sound")
	await wait_seconds(0.7)
	assert_eq(SoundManager.sound_effects.busy_players.size(), 0, "players come back")
	assert_lte(SoundManager.sound_effects.available_players.size(), 8, "and the pool shrinks again")

# ---- Road Generator
func test_a_road_follows_its_curve() -> void:
	var curve := Curve3D.new()
	for i in 6:
		curve.add_point(Vector3(sin(i * 1.3) * 30, i * 1.5, i * 60), Vector3(0, 0, -20), Vector3(0, 0, 20))
	var t := Time.get_ticks_msec()
	var manager := RoadBuilder.along(curve, 12.0, 2)
	add_child_autofree(manager)
	await wait_process_frames(2)
	print("@@ road %d m built in %d ms" % [curve.get_baked_length(), Time.get_ticks_msec() - t])
	var road := manager.get_node("Road") as RoadContainer
	var points := road.get_roadpoints().size()
	assert_eq(road.get_segments().size(), points - 1, "every pair of points has a piece of road")
	await wait_physics_frames(2)
	var space := manager.get_world_3d().direct_space_state
	var missed := 0
	for i in range(5, int(curve.get_baked_length()) - 5, 5):
		var on := curve.sample_baked(i, true)
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(on + Vector3.UP * 5, on - Vector3.UP * 5))
		missed += int(hit.is_empty() or absf(hit.position.y - on.y) > 0.5)
	assert_eq(missed, 0, "the road is under the curve, with collision")

# ---- Sky3D
func test_the_sky_gets_the_kits_wind_and_reports_its_hour() -> void:
	var wind: Node = preload("res://kit/wind.gd").new()
	wind.name = "Wind"
	get_tree().root.add_child(wind)
	wind.strength = 12.0
	wind.direction_degrees = 90.0
	var sky := Sky3D.new()
	sky.add_child(preload("res://joins/sky_clock.gd").new())
	add_child_autofree(sky)
	sky.pause()
	sky.current_time = 18.5
	await wait_process_frames(3)
	assert_almost_eq(sky.wind_speed, 12.0, 0.01)
	assert_almost_eq(rad_to_deg(sky.wind_direction), -90.0, 0.1, "from the west, blowing toward +X")
	print("@@ cloud direction ", sky.sky._cloud_direction, " kit wind ", wind.direction())
	assert_almost_eq(Performance.get_custom_monitor(&"sky/hour"), 18.5, 0.01)
	wind.queue_free()

# ---- Rillwake, no compute here
func test_water_falls_back_to_the_kits_waves() -> void:
	var water := FlowingWater.new()
	add_child_autofree(water)
	var cells := PackedFloat32Array()
	cells.resize(water.cells.x * water.cells.y * 4)
	var started := water.begin(cells, cells)
	print("@@ solver started headless: ", started)
	if not started:
		water.time = 1.0
		assert_almost_eq(water.height_at(3.0, 4.0), WaterWaves.height(water.waves, Vector2(3, 4), 1.0), 0.0001)

# ---- OpenXR Vendors
func test_the_rig_starts_flat_with_the_vendor_plugin_and_no_headset() -> void:
	assert_true(ClassDB.class_exists(&"OpenXRFbPassthroughExtension"), "the plugin is loaded")
	var rig: Node3D = preload("res://xr_rig.gd").new()
	add_child_autofree(rig)
	assert_eq(rig.mode, rig.Mode.FLAT)
