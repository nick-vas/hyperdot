# Deliberately broken when registered as an autoload (Test-ShotSize.ps1 does, in a copy): restores a "saved" window size
# at startup, as a settings autoload would (#463 review).
extends Node


func _ready() -> void:
	get_window().size = Vector2i(400, 240)
