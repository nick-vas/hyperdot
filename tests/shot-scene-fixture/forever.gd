extends Node2D
# Starts itself again every frame, so shot often looks between two scenes.


func _process(_delta: float) -> void:
	get_tree().reload_current_scene()
