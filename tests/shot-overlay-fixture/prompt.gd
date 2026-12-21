# Deliberately broken: shows itself every frame, as a button prompt the game keeps visible would, so hiding its group before
# the picture does not stick and shot reports it as shown again (#465).
extends ColorRect


func _process(_delta: float) -> void:
	visible = true
