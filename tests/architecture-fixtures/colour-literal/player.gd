extends Node2D

var tint := Color(1, 0, 0)
var hurt := Color("#ff0000")
var ok := Color.WHITE
var from_owner := Colours.DANGER
var faded := Color(1, 1, 1, 0.5)
var gone := Color(0, 0, 0, 0)
var packed := Color.hex(0xff8000ff)
var tiny := Color(1e-3, 0, 0)


func _ready() -> void:
	modulate = Color8(255, 128, 0)
	self_modulate = Color(tint.r, tint.g, tint.b, 0.5)
	print("Color(1, 0, 0)")  # Color(0, 1, 0) in a comment
