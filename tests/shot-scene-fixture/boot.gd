extends Node2D
# A boot scene that goes to the menu at once.


func _ready() -> void:
	get_tree().change_scene_to_file.call_deferred("res://menu.tscn")
