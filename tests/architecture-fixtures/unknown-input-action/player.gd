extends Node

const SHOOT := &"shoot"
const JUMP := &"jump"

func _ready() -> void:
	InputMap.add_action("late")

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("jmup"): # flagged
		print("jump")
	if event.is_action_pressed(JUMP) or event.is_action_pressed("ui_accept"):
		print("jump")

func _physics_process(_delta: float) -> void:
	var move := Input.get_vector("left", "ui_right", &"ui_up", "ui_down") # flagged
	var turn := Input.get_axis("look left", "look right") # flagged
	if Input.is_action_just_pressed(SHOOT): # flagged
		print(move, turn)
	if Input.is_action_pressed("late"):
		print("late")
	if InputMap.has_action("mod_only") and Input.is_action_pressed("mod_only"):
		print("a mod's action, asked for first")
	# Input.is_action_pressed("nothing")
	print("Input.is_action_pressed('nothing')")
