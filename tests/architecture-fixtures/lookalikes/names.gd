extends Node2D
const LATE := "late"
var timer := 0.0
var action := "dash"
var editor := OS.has_feature("editor")
var path := "res://defaults.cfg"
func _process(delta: float) -> void:
	timer -= delta
	if timer > 0.0:
		return
	timer = 0.2
	position.x += 16
func save_to(path: String) -> void:
	var cfg := ConfigFile.new()
	cfg.save(path)
	if editor:
		cfg.save("res://x.cfg")
	if OS.has_feature("editor_runtime"):
		cfg.save("res://y.cfg")
	cfg.save("res://BAD.cfg")
func q(undo_stack: Object) -> void:
	for action in ["jump", "fire"]:
		Input.is_action_pressed(action)
	undo_stack.is_action("paint")
	Input.is_action_pressed("p{0}".format([1]))
	if InputMap.has_action("mod") and Input.is_action_pressed("mod"):
		pass
	InputMap.add_action(LATE)
	Input.is_action_pressed("BADTYPO")
