extends Node2D
# Takes keys that are in no property list.

var _values := {}


func _set(property: StringName, value: Variant) -> bool:
	if property.begins_with("slot_"):
		_values[property] = value
		return true
	return false
