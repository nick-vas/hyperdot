extends Node

@export var exposure := 2.0


func _ready() -> void:
	var environment := (get_parent().get_node("WorldEnvironment") as WorldEnvironment).environment
	environment.tonemap_exposure = exposure
