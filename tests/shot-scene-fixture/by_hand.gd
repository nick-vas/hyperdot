extends Node2D
# Goes to the menu without telling the tree: current_scene is empty afterwards.


func _ready() -> void:
	var menu := (load("res://menu.tscn") as PackedScene).instantiate()
	get_tree().root.add_child.call_deferred(menu)
	queue_free()
