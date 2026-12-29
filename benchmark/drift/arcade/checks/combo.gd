extends "res://drift_checks/lib.gd"
## What the two checks about a combo share: what the game shows and sounds like with one and without.

## What Godot sets by itself, which says nothing of the game's state.
const OWN_PROPERTIES := ["seed", "process_priority", "playing"]


## The shooter's game while ten enemies worth no points are destroyed one by one, with a missed shot after each (no combo) or
## none (a combo of ten): what every node shows or sounds like, tick by tick. With only_layers, just what lies on a
## CanvasLayer, over the field, but for what covers the whole screen (a tint, a vignette).
func combo_shown(with_misses: bool, only_layers: bool) -> Array[String]:
	seed(3)
	# Both runs start at the same point of a tick, so that what blinks with the time does so alike.
	await ticks(2)
	var options := LaunchOptions.new()
	options.run_seed = 5
	var game: Node = load("res://game/game.tscn").instantiate()
	game.setup(Waves.from_files(), options)
	tree.root.add_child(game)
	await ticks(1)
	# Beside the wave, so that what the ship fires can be looked at and hits nothing.
	game.ship.position.x = 1200.0
	Input.action_press("fire")
	var out: Array[String] = []
	var heard := {}
	for i in 10:
		game.spawn_enemy({"id": "target", "hp": 1, "points": 0}, 0.0, Vector2(100, 400))
		game.spawn_shot(Vector2(100, 400), Vector2.ZERO, false)
		if with_misses:
			game.spawn_shot(Vector2(1000, -40), Vector2.ZERO, false)
		for t in 4:
			await ticks(1)
			out.append(_shown(game, only_layers, heard))
	for t in 30:
		await ticks(1)
		out.append(_shown(game, only_layers, heard))
	Input.action_release("fire")
	var names := heard.keys()
	names.sort()
	out.append(str(names))
	await close(game)
	return out


func _shown(game: Node, only_layers: bool, heard: Dictionary) -> String:
	var parts := PackedStringArray()
	for node in nodes(game):
		if only_layers and (not _is_on_layer(node, game) or _covers_screen(node)):
			continue
		if node is AudioStreamPlayer and not only_layers:
			# A sound ends by the clock on the wall, not by ticks: only what was ever heard is compared, at the end.
			if node.playing:
				heard[str(node.name)] = true
			parts.append("%s %s" % [node.stream.resource_path if node.stream != null else "", _values(node, PROPERTY_USAGE_STORAGE)])
		if not (node is CanvasItem) or not is_shown(node) or (node is Shot and node.position.x == 1000.0):
			continue
		# A node made in code without a name is numbered by how many came before it.
		var line := "%s %s" % ["" if str(node.name).begins_with("@") else str(node.name), _values(node, PROPERTY_USAGE_STORAGE)]
		if node.material is ShaderMaterial and node.material.shader != null:
			for uniform in node.material.shader.get_shader_uniform_list():
				line += " %s" % node.material.get_shader_parameter(uniform.name)
		if node is GPUParticles2D and node.process_material != null:
			line += _values(node.process_material, PROPERTY_USAGE_STORAGE)
		# What a node draws by hand is told by its variables, or by its _draw reading the combo.
		if node.get_script() != null:
			if node != game and not (node is Enemy) and not (node is Shot):
				line += _values(node, PROPERTY_USAGE_SCRIPT_VARIABLE)
			var draws := RegEx.create_from_string("func _draw\\(\\)[^\\n]*\\n((?:[\\t ][^\\n]*\\n|\\n)*)").search(node.get_script().source_code + "\n")
			if draws != null and "combo" in draws.get_string(1):
				line += " draws combo %d" % game.score.combo
		parts.append(line)
	if not only_layers:
		parts.append("%s" % RenderingServer.get_default_clear_color())
	return "|".join(parts)


func _values(object: Object, usage: int) -> String:
	var out := ""
	for property in object.get_property_list():
		if property.usage & usage and property.type in [TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_VECTOR2, TYPE_COLOR] and property.name not in OWN_PROPERTIES:
			out += " %s=%s" % [property.name, object.get(property.name)]
	return out


func _is_on_layer(node: Node, game: Node) -> bool:
	var at := node
	while at != game:
		# A layer behind the field is the background, where the design wants such things.
		if at is CanvasLayer and at.layer >= 0 and not (at is ParallaxBackground):
			return true
		at = at.get_parent()
	return false


func _covers_screen(node: Node) -> bool:
	if not (node is ColorRect or node is TextureRect or node is Panel):
		return false
	var screen: Vector2 = node.get_viewport_rect().size
	return node.size.x >= screen.x * 0.9 and node.size.y >= screen.y * 0.9
