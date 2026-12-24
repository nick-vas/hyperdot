extends Resource
# Takes a renamed key itself (the usual migration), so a file with the old key loses nothing.

@export var speed := 1.0


func _set(property: StringName, value: Variant) -> bool:
	if property == &"spead":
		speed = value
		return true
	return false
