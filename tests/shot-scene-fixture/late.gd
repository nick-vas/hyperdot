extends Node2D
# A splash scene that goes to the menu after three frames.


func _ready() -> void:
	for n in 3:
		await get_tree().process_frame
	get_tree().change_scene_to_file("res://menu.tscn")
