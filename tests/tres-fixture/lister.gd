@tool
extends Node2D
# Lists its keys itself, "power" only in some states, and fails while no tree is there.

var mode := 0
var power := 1.0


func _get_property_list() -> Array[Dictionary]:
	var list: Array[Dictionary] = [{"name": "mode", "type": TYPE_INT, "usage": PROPERTY_USAGE_STORAGE}]
	if mode == 1:
		list.append({"name": "power", "type": TYPE_FLOAT, "usage": PROPERTY_USAGE_STORAGE})
	get_node("Missing").get_path()  # an error outside the editor's tree: the list is lost, the scene is still good
	return list
