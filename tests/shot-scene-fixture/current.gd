extends Node2D
# Uses current_scene as it enters the tree and in _ready, which a normal start allows.


func _enter_tree() -> void:
	get_tree().current_scene.name = "Renamed"


func _ready() -> void:
	get_tree().current_scene.add_child(Label.new())
