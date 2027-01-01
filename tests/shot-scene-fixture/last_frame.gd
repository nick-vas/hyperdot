extends Node2D
# Goes to the menu in the frame that is pictured (shot -Frames 10).

var _frames := 0


func _process(_delta: float) -> void:
	_frames += 1
	if _frames == 11:
		get_tree().change_scene_to_file("res://menu.tscn")
