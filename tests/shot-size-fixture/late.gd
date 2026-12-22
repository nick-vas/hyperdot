# Deliberately broken: sets its window size on its third frame, after shot's first-frame restore (#463 review).
extends ColorRect

var _frames := 0


func _process(_delta: float) -> void:
	_frames += 1
	if _frames == 3:
		get_window().size = Vector2i(400, 240)
