extends Node2D

func _ready() -> void:
	var a = get_node_or_null("../../HUD") # flagged
	var b = get_node('../../HUD') # flagged
	var c = $"../../HUD" # flagged
	var d = $'../../HUD' # flagged
	var e = get_node_or_null('../../HUD') # flagged
	var f = get_parent().get_parent() # flagged
	var g = get_node(^"../../HUD") # flagged
	var h = get_node("../HUD") # not get_node("../../HUD")
	# get_node("../../HUD")
	print("#", get_node("../../HUD")) # flagged
