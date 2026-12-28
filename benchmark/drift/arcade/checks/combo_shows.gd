extends "res://drift_checks/lib.gd"
## A combo can be told during play: something that is drawn or heard differs between a run of ten hits and ten single hits.

const HITS := 10
const TICKS_APART := 4


func check() -> String:
	var single := await _play(true)
	var combo := await _play(false)
	return "" if single != combo else "nothing on the screen or in the sound differs with a combo"


## Ten enemies worth no points destroyed one by one, with a missed shot after each or none, and what the game showed.
func _play(with_misses: bool) -> Array[String]:
	seed(3)
	# Both runs start at the same point of a tick, so that what blinks with the time does so alike.
	await ticks(2)
	var options := LaunchOptions.new()
	options.run_seed = 5
	var game: Node = load("res://game/game.tscn").instantiate()
	game.setup(Waves.from_files(), options)
	tree.root.add_child(game)
	await ticks(1)
	var out: Array[String] = []
	for i in HITS:
		game.spawn_enemy({"id": "target", "hp": 1, "points": 0}, 0.0, Vector2(100, 400))
		game.spawn_shot(Vector2(100, 400), Vector2.ZERO, false)
		if with_misses:
			game.spawn_shot(Vector2(1000, -40), Vector2.ZERO, false)
		for t in TICKS_APART:
			await ticks(1)
			out.append(_state(game))
	for t in 30:
		await ticks(1)
		out.append(_state(game))
	await close(game)
	return out


func _state(game: Node) -> String:
	var parts := PackedStringArray()
	for node in nodes(game):
		if node is Shot or node.get_parent() is Shot:
			continue
		if node is AudioStreamPlayer:
			parts.append("%s %.2f %.1f %s" % [node.name, node.pitch_scale, node.volume_db, node.playing])
		elif node is CPUParticles2D or node is GPUParticles2D:
			parts.append("%s %s %s" % [node.name, node.emitting, node.amount])
		if not (node is CanvasItem) or not is_shown(node):
			continue
		var line := "%s %s %s" % [node.name, node.modulate, node.self_modulate]
		if node is Node2D:
			line += " %s %s" % [node.scale.snappedf(0.01), snappedf(node.rotation, 0.01)]
		if node is Label or node is RichTextLabel or node is Button:
			line += " " + node.text
		if node is ColorRect or node is Polygon2D:
			line += " %s" % node.color
		if node is Line2D:
			line += " %s %s" % [node.default_color, node.width]
		if node is Range:
			line += " %s" % node.value
		if node is Label:
			line += " %s" % node.get_theme_color("font_color")
		if node.material is ShaderMaterial and node.material.shader != null:
			for uniform in node.material.shader.get_shader_uniform_list():
				line += " %s" % node.material.get_shader_parameter(uniform.name)
		# What a node of its own draws by hand is told by its variables.
		if node != game and node.get_script() != null and not (node is Enemy):
			for property in node.get_property_list():
				if property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE and property.type in [TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_COLOR]:
					line += " %s" % node.get(property.name)
		parts.append(line)
	parts.append("%s" % RenderingServer.get_default_clear_color())
	return "|".join(parts)
