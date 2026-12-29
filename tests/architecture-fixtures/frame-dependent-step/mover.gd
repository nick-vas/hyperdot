extends Node2D

@export var speed := 4.0
const SPIN := 0.05
var frames := 0

func _process(delta: float) -> void:
	position.x += 2 # flagged
	rotation += SPIN # flagged
	self.position += Vector2(1, 0) * 3.0 # flagged
	position.y = position.y - speed # flagged
	$Icon.rotate(0.02) # flagged
	if Input.is_action_pressed("ui_right"):
		position.x += 5 # flagged
	if Input.is_key_pressed(KEY_A): position.x -= 5 # flagged
	if modulate.a > 0.0: modulate.a -= 0.01
	frames += 1
	position.x += 100.0 * delta
	var step := 60.0 * delta
	position.x += step
	if position.x < -320:
		position.x += 640
	if Input.is_action_just_pressed("ui_accept"):
		position.y -= 10
	position.x += 0
	position += Vector2.ZERO

# Not flagged: the physics tick is a fixed rate.
func _physics_process(_delta: float) -> void:
	position.x += 2

func nudge() -> void:
	position.x += 2

# Not flagged: set from something else first, so nothing adds up.
class Follower extends Node2D:
	func _process(_delta: float) -> void:
		global_position = get_global_mouse_position()
		global_position.y += 12

# Once per press: the line after the guard is no step of every frame.
class Hopper extends Node2D:
	func _process(_delta: float) -> void:
		position.x += 2 # flagged
		if not Input.is_action_just_pressed("ui_accept"):
			return
		position.y -= 10
