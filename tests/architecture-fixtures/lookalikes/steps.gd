extends Control
func _process(_delta: float) -> void:
	var rect := Rect2(1, 2, 3, 4)
	rect.position -= Vector2(4, 4)
	var cb = func():
		position.x += 5
	size = $B.size
	size += Vector2(4, 4)
	$Shadow.position = $Player.position
	if rotation == 0.0:
		print(size)
	position.x += 2 # BAD
	rotation += 0.1 # BAD
	if not Input.is_action_pressed("jump"):
		return
	$S.position.x += 3 # BAD
	$S.look_at(Vector2.ZERO)
	$S.rotation += 1.5
	var offset := Vector2.ZERO
	offset += Vector2(4, 4)
	$S.offset += Vector2(4, 4) # BAD
