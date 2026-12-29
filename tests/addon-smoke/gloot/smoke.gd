extends "res://smoke_base.gd"

const BagSave := preload("res://joins/bag_save.gd")


func run() -> void:
	var bag := _bag()
	bag.create_and_add_item("coin").set_stack_size(7)
	bag.create_and_add_item("axe").set_property("rune_at", Vector2i(3, 4))
	var text := JSON.stringify(BagSave.save(bag))
	var other := _bag()
	check(BagSave.restore(other, JSON.parse_string(text)) == [] and JSON.stringify(other.serialize()) == text, "with bag_save.gd a bag survives a JSON save")
	check(other.get_items()[0].get_stack_size() == 7 and other.get_items()[1].get_property("rune_at") == Vector2i(3, 4), "stacks and properties are the same")
	var gone: Variant = BagSave.restore(other, JSON.parse_string(text.replace('"coin"', '"removed_item"')))
	check(gone == ["removed_item"] and other.get_item_count() == 1, "an item the game no longer has is left out and named")
	check(BagSave.restore(other, {"items": [{}, 3]}) == null and other.get_item_count() == 0, "a broken save leaves the bag empty")
	var refused := 0
	var kinds: Array = [[1, 2], {"a": 1}, PackedInt32Array([1]), Rect2(0, 0, 1, 1)]      # harmless, but not plain
	for value: Variant in kinds:
		bag.clear()
		bag.create_and_add_item("coin").set_property("extra", value)
		refused += int(BagSave.restore(bag, bag.serialize()) == null)
	check(refused == kinds.size(), "values that are not plain are refused (%d of %d)" % [refused, kinds.size()])
	bag.clear()
	bag.create_and_add_item("coin").set_property("image", "")
	check(BagSave.restore(bag, JSON.parse_string(JSON.stringify(BagSave.save(bag)))) == [] and bag.get_items()[0].get_property("image") == "", "an item with no picture is kept")
	bag.clear()
	bag.create_and_add_item("coin")
	check(BagSave.restore(bag, JSON.parse_string(JSON.stringify(bag.serialize()).replace("items.json", "other.json"))) == [] and bag.protoset.resource_path == "res://items.json", "the item list comes from the game, not from the save")
	_limits()
	_slot()


func _limits() -> void:
	var bag := _bag()
	var grid := GridConstraint.new()
	bag.add_child(grid)
	grid.size = Vector2i(6, 4)
	for id: String in ["coin", "sword", "axe"]:
		bag.create_and_add_item(id)
	grid.set_item_position(bag.get_items()[1], Vector2i(2, 3))
	grid.set_item_position(bag.get_items()[2], Vector2i(5, 1))
	var saved: Dictionary = JSON.parse_string(JSON.stringify(BagSave.save(bag)).replace('"coin"', '"removed_item"'))
	var other := _bag()
	other.add_child(GridConstraint.new())
	var gone: Variant = BagSave.restore(other, saved)
	var back: GridConstraint = other.get_constraint(GridConstraint)
	check(gone == ["removed_item"] and back.size == Vector2i(6, 4) and back.get_item_position(other.get_items()[0]) == Vector2i(2, 3) and back.get_item_position(other.get_items()[1]) == Vector2i(5, 1), "items keep their places in the grid when one before them is gone")
	var refused := 0
	for key: String in ["size", "item_positions"]:
		var broken: Dictionary = saved.duplicate(true)
		for kind: String in broken.constraints:
			broken.constraints[kind].data.erase(key)
		refused += int(BagSave.restore(other, broken) == null and other.get_item_count() == 0)
	check(refused == 2, "a grid without its size or its places is a broken save (%d of 2)" % refused)


func _slot() -> void:
	var slot := ItemSlot.new()
	slot.protoset = load("res://items.json")
	add_child(slot)
	slot.equip(InventoryItem.new(slot.protoset, "sword"))
	slot.get_item().set_property("level", 3)
	var text := JSON.stringify(slot.serialize())
	check(BagSave.restore_slot(slot, JSON.parse_string(text)) == [] and slot.get_item().get_property("level") == 3, "a slot is saved the same way")
	check(BagSave.restore_slot(slot, JSON.parse_string(text.replace("sword", "removed_item"))) == ["removed_item"] and slot.get_item() == null, "and leaves out an item that is gone")


func _bag() -> Inventory:
	var bag := Inventory.new()
	bag.name = "Bag"
	bag.protoset = load("res://items.json")
	var place := Node.new()      # its own, so that each keeps the name "Bag"
	add_child(place)
	place.add_child(bag)
	return bag
