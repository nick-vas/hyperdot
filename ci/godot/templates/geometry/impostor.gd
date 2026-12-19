## Impostors (#410): a far-away model drawn as one textured quad that turns to face the camera. bake() renders the model
## once into a texture, sprite() makes the Sprite3D that shows it, and link() swaps the two by distance with visibility
## ranges. Suits round things seen from any side (trees, rocks, distant buildings): the quad shows the model's front from
## every side. Copy it into the game (the C# twin is Impostor.cs); .agents/skills/asset-pipeline/geometry.md;
## tests/Test-Geometry.ps1 measures it.
##
##   var texture := await Impostor.bake(tree, self, 256, $Sun, $WorldEnvironment.environment)
##   var far := Impostor.sprite(texture, Impostor.bounds(tree))
##   Impostor.link(tree, far, 80.0, 4.0)
class_name Impostor
extends RefCounted


## The model's box in its own space: every MeshInstance3D and MultiMeshInstance3D under it (itself included), through
## their transforms; lights, particles and probes are left out (a lamp's range is not its size). Needs no tree.
static func bounds(model: Node3D) -> AABB:
	var box := AABB()
	var first := true
	var stack: Array = [[model, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var node: Node = item[0]
		var to_model: Transform3D = item[1]
		if node is MeshInstance3D or node is MultiMeshInstance3D:
			var part: AABB = to_model * (node as VisualInstance3D).get_aabb()
			box = part if first else box.merge(part)
			first = false
		for child in node.get_children():
			if child is Node3D:
				stack.append([child, to_model * (child as Node3D).transform])
	return box


## The side of the square view that holds the box from any side: the larger of its width (x or z) and its height.
static func view_size(box: AABB) -> float:
	return maxf(maxf(box.size.x, box.size.z), box.size.y)


## Renders a copy of the model as it is now (the model itself is not touched; the copy has no scripts) seen along -Z,
## its front (+Z, Vector3.MODEL_FRONT) to the camera, into a pixels x pixels texture with a
## transparent background, lit by a copy of light and drawn with environment when given (without them it is unlit and
## dark). Awaits one drawn frame; host is any node in the tree. Returns null where nothing is drawn (headless).
static func bake(model: Node3D, host: Node, pixels := 256, light: Light3D = null, environment: Environment = null) -> ImageTexture:
	if DisplayServer.get_name() == "headless":
		return null
	var box := bounds(model)
	var side := view_size(box)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(pixels, pixels)
	viewport.transparent_bg = true
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	# A plain copy of the nodes as they are (overrides kept), without scripts, signals or groups, which could move or
	# change it: not re-instantiated from its scene file, which would bring the scene's scripts back.
	var copy := model.duplicate(0) as Node3D
	copy.transform = Transform3D.IDENTITY
	viewport.add_child(copy)
	if light:
		var lamp := light.duplicate() as Light3D
		# Where the light is relative to the model, as the copy stands at the origin.
		lamp.transform = model.global_transform.affine_inverse() * light.global_transform if light.is_inside_tree() and model.is_inside_tree() else light.transform
		viewport.add_child(lamp)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = side
	camera.near = 0.05
	camera.far = side * 2.0 + 1.0
	camera.position = box.get_center() + Vector3(0, 0, side + 0.5)
	if environment:
		# A transparent background still needs the clear colour mode: a sky would fill it.
		var env := environment.duplicate() as Environment
		env.background_mode = Environment.BG_CLEAR_COLOR
		camera.environment = env
	viewport.add_child(camera)
	camera.current = true
	host.add_child(viewport)
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	viewport.queue_free()
	if image == null or image.is_empty():
		return null
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


## The Sprite3D that shows the texture where the box is, the size the model is: it turns around Y to face the camera,
## cuts the transparent background off as opaque geometry does (no sorting), is unshaded (the light is in the texture)
## and casts no shadow (a turning quad's shadow turns with it).
static func sprite(texture: Texture2D, box: AABB) -> Sprite3D:
	var quad := Sprite3D.new()
	quad.texture = texture
	quad.pixel_size = view_size(box) / texture.get_width()
	quad.position = box.get_center()
	quad.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	quad.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	quad.shaded = false
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return quad


## Draws the model nearer than distance (from the quad, at the model's centre) and the quad beyond it. margin is the
## hysteresis either side of the switch: a camera going out swaps at distance + margin, coming back at distance - margin, so
## standing on the line does not flicker. Every part of the model follows the quad (visibility_parent), so the model swaps as
## one, however wide; a part's own ranges (hand-made LODs) still apply within it, and a part that already follows another
## node keeps it. The quad becomes the model's sibling, placed where the model is: the model needs a parent.
static func link(model: Node3D, quad: Sprite3D, distance: float, margin := 0.0) -> void:
	quad.visibility_range_begin = distance
	quad.visibility_range_begin_margin = margin
	quad.transform = model.transform * quad.transform
	model.add_sibling(quad)
	var stack: Array[Node] = [model]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is GeometryInstance3D and (node as GeometryInstance3D).visibility_parent.is_empty():
			(node as GeometryInstance3D).visibility_parent = node.get_path_to(quad)
		stack.append_array(node.get_children())
