extends Node2D


func _init() -> void:
	var made := Node2D.new()
	made.name = "Made"
	add_child(made)
