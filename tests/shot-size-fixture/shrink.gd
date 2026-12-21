# Deliberately broken: sets its own window size in _ready, as a settings screen restoring a saved resolution would. The size
# carries into every later scene shot takes in the same Godot (#463).
extends ColorRect


func _ready() -> void:
	get_window().size = Vector2i(400, 240)
