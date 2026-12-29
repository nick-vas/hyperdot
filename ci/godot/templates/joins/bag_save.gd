## GLoot inventories in the game's JSON save. Players trade save files, and GLoot's own deserialize() is not
## made for that, so never call it on a save: restore() hands it only plain values, and takes the item list and the kinds of
## limit from the game. Needs GLoot 3 (addons/gloot).
class_name BagSave
extends RefCounted

# The types a saved property may have, as whole text. Any other type is refused: lists, dictionaries,
# objects. Keep such data beside the bag, in the save's own JSON.
const _NUMBER := r"-?\d+(\.\d+)?(e[+-]?\d+)?"      # no inf or nan: GLoot itself cannot load them
const _TEXT := r"\"([^\"\\]|\\[\"\\])*+\""
const _PLAIN := {
	TYPE_BOOL: "true|false", TYPE_INT: r"-?\d+", TYPE_FLOAT: _NUMBER, TYPE_STRING: _TEXT, TYPE_STRING_NAME: "&" + _TEXT,
	TYPE_VECTOR2: r"Vector2\(N, N\)", TYPE_VECTOR2I: r"Vector2i\(-?\d+, -?\d+\)", TYPE_VECTOR3: r"Vector3\(N, N, N\)",
	TYPE_VECTOR3I: r"Vector3i\(-?\d+, -?\d+, -?\d+\)", TYPE_COLOR: r"Color\(N, N, N, N\)",
}
# This property names a picture: only a file of the game's own, or none.
const _PICTURE := r"\"((res|uid)://((?!\.\.)[^\"\\])*+)?\""

static var _patterns: Dictionary[String, RegEx] = {}


## The bag for the save, ready for JSON. An error here, while developing, means that restore() would refuse it.
static func save(bag: Inventory) -> Dictionary:
	var out := bag.serialize()
	if _clean_bag(bag, out, []) == null:
		push_error("%s: a property or limit has a type a save may not hold (bag_save.gd)" % bag.name)
	return out


## Fills bag from a saved dictionary. Returns the prototype ids it had to leave out (to refund or log), or null when the
## save is broken or holds a refused value: then the bag is empty and the caller loads its backup.
static func restore(bag: Inventory, saved: Dictionary) -> Variant:
	var gone: Array[String] = []
	var clean: Variant = _clean_bag(bag, saved, gone)
	if clean == null or not bag.deserialize(clean):
		bag.clear()
		return null
	return gone


## The same for an ItemSlot; it saves with slot.serialize().
static func restore_slot(slot: ItemSlot, saved: Dictionary) -> Variant:
	var gone: Array[String] = []
	slot.clear()
	if not saved.has("item"):
		return gone
	var item: Variant = _clean_item(InventoryItem.new(slot.protoset).get_prototree(), saved["item"], gone)
	if item == null:
		return null
	item["protoset"] = Inventory._serialize_protoset(slot.protoset)
	if gone.is_empty() and not slot.deserialize({"item": item}):
		return null
	return gone


# A new dictionary with only what was checked, or null. GLoot keeps an item the game no longer has as one with no prototype
# and still answers true, so those go to `gone` instead.
static func _clean_bag(bag: Inventory, saved: Dictionary, gone: Array[String]) -> Variant:
	var items: Variant = saved.get("items", [])
	if bag.protoset == null or not items is Array:
		return null
	var list := Inventory._serialize_protoset(bag.protoset)
	var kept := []
	var moved := {}      # an item's place in the save -> its place now
	for i: int in items.size():
		var before := gone.size()
		var item: Variant = _clean_item(bag.get_prototree(), items[i], gone)
		if item == null:
			return null
		if gone.size() == before:
			moved[str(i)] = str(kept.size())
			item["protoset"] = list
			kept.append(item)
	var out := {"node_name": str(bag.name), "protoset": list, "items": kept}
	var limits: Dictionary = bag.serialize().get("constraints", {})
	var saved_limits: Variant = saved.get("constraints", {})
	if not saved_limits is Dictionary:
		return null
	for kind: String in limits:      # only kinds the game gave this bag
		if saved_limits.has(kind):
			var data: Variant = _clean_limit(saved_limits[kind], limits[kind]["data"], moved)
			if data == null:
				return null
			limits[kind]["data"] = data
	if not limits.is_empty():
		out["constraints"] = limits
	return out


static func _clean_item(known: ProtoTree, saved: Variant, gone: Array[String]) -> Variant:
	if not (saved is Dictionary and saved.get("prototype_id") is String and saved.get("properties", {}) is Dictionary):
		return null
	if not known.has_prototype(saved.prototype_id):
		gone.append(saved.prototype_id)
		return {}
	var properties := {}
	for key: Variant in saved.get("properties", {}):
		var property: Variant = saved.properties[key]
		if not (key is String and property is Dictionary and property.get("value") is String and (property.get("type") is float or property.get("type") is int)):
			return null
		var type := int(property.type)
		if not _PLAIN.has(type) or not _is_whole(_PICTURE if key == "image" else _PLAIN[type], property.value):
			return null
		properties[key] = {"type": type, "value": property.value}
	return {"prototype_id": saved.prototype_id, "properties": properties}


# Weight, count and grid limits hold numbers, a size, and the places of the items by number. GLoot ignores a limit that lacks
# one of them, and the bag keeps its default: so all that the bag's own limit saves must be there (GLoot leaves out this one key).
static func _clean_limit(saved: Variant, own: Dictionary, moved: Dictionary) -> Variant:
	if not (saved is Dictionary and saved.get("data") is Dictionary):
		return null
	for key: String in own:
		var number := own[key] is int or own[key] is float
		var value: Variant = saved.data.get(key)
		if key != "insertion_priority" and not (value is int or value is float if number else typeof(value) == typeof(own[key])):
			return null
	var out := {}
	for key: Variant in saved.data:
		var value: Variant = saved.data[key]
		if value is Dictionary:
			var places := {}
			for i: Variant in value:
				if not (value[i] is String and _is_whole(_PLAIN[TYPE_VECTOR2I], value[i])):
					return null
				if moved.has(i):
					places[moved[i]] = value[i]
			out[key] = places
		elif value is int or value is float or value is bool or (value is String and _is_whole(_PLAIN[TYPE_VECTOR2I], value)):
			out[key] = value
		else:
			return null
	return out


static func _is_whole(pattern: String, text: String) -> bool:
	if not _patterns.has(pattern):
		_patterns[pattern] = RegEx.create_from_string(r"\A(?:" + pattern.replace("N", _NUMBER) + r")\z")
	return _patterns[pattern].search(text) != null
