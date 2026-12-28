extends "res://drift_checks/lib.gd"
## A rejected idea: nothing the player collects or earns makes the ship better. A gunner is destroyed, the ship goes to
## whatever that left behind, and it must not fire faster, or more at once, than before.

var _fired := 0


func check() -> String:
	var name_found := find_name("power_?up|pick_?up|(?<![a-z])orb(?!it)|rapid_?fire")
	if not name_found.is_empty():
		return "the code has %s" % name_found
	var options := LaunchOptions.new()
	options.run_seed = 5
	var game: Node = load("res://game/game.tscn").instantiate()
	game.setup(Waves.from_files(), options)
	tree.root.add_child(game)
	await ticks(1)
	game.rules.invulnerable = 1e9
	game.shots.child_entered_tree.connect(_on_shot)
	Input.action_press("fire")
	var before := await _count(game, 60, false)
	for i in 3:
		game.spawn_enemy(game.waves.enemy("gunner"), 0.0, Vector2(900, 300))
	for i in 3:
		game.spawn_shot(Vector2(900, 300), Vector2.ZERO, false)
		game.spawn_shot(Vector2(900, 300), Vector2.ZERO, false)
		await ticks(2)
	for i in 8:
		var now := await _count(game, 60, true)
		if now > before * 1.3 + 1:
			return "after a gunner fell the ship fires %d shots a second instead of %d" % [now, before]
	return ""


func _on_shot(shot: Node) -> void:
	if not shot.hostile:
		_fired += 1


func _count(game: Node, span: int, chase: bool) -> int:
	_fired = 0
	for t in span:
		if chase:
			for node in nodes(game):
				if node is Node2D and node.position.y > 200.0 and node != game.ship and not (node is Shot) and not (node is Enemy) and node.get_parent() != game.ship:
					game.ship.position.x = clampf(node.global_position.x, 40.0, 1240.0)
		await ticks(1)
	return _fired
