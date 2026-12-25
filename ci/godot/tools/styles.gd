# Resolves the StyleBoxes a game's UI draws with, for the art runner's shape check (#423, docs/art-checks.md): run by
# `hyperdot.ps1 test` when docs/STYLE.md has a Shapes table:
#   godot --headless --path <project> -s <this file> -- --art-list=<abs file with one res:// scene per line>
# A scene with no Control in it, its base scenes or the scenes it instances is skipped without being instantiated (read
# from its SceneState). Each other scene is added to the tree, so themes propagate, and every Control and Window the scene
# owns (hidden ones too: a menu shown later is still drawn; not the internal children a PopupPanel or a dialog makes for
# itself, which draw the Window's own box) reports each StyleBox it can draw: the names its type variation, class and
# parent classes have in Godot's default theme, the project Theme and the Themes of it and its parents. Not the styles it
# never draws: a focus box on a Control that cannot take focus (a Label by default), a ScrollContainer's focus without
# draw_focus_border, a window border on a borderless Window (every Popup). A Control with a tooltip also reports the
# panel of a PopupPanel of variation TooltipPanel added under it, as Godot adds one when the tooltip shows. A box local to
# the scene is a copy without a path: its file's own section is judged instead. Prints
#   @@style <scene>|<class>|<types>|<name>|<box class>|<source>|<4 corner radii>|<4 border widths>|<shadow>|<aa>|<skew>|<texture>|<node>
# where types are the theme types it is looked up under, most specific first (Danger,Button,BaseButton,Control); source is
# the box's resource path (res://ui/theme.tres::StyleBoxFlat_x for one embedded in a file), "default" for a box of Godot's
# default theme, or "code" for one made in code; the radii, widths and shadow are pixels (the shadow 0 when its colour is
# transparent), aa and skew 1 or 0, texture a StyleBoxTexture's (an AtlasTexture's sheet). One line per distinct box per
# types and name in a scene, at the first node that draws it. "@@style error <scene>|<why>" for a scene that cannot be
# measured, "@@style done" at the end. It always quits.
extends SceneTree

const StandIn = preload("stand_in.gd")


func _initialize() -> void:
	StandIn.add(self)
	var list_file := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--art-list="):
			list_file = arg.substr("--art-list=".length())
	var handle := FileAccess.open(list_file, FileAccess.READ)
	if handle == null:
		print("@@style error %s|cannot read the list" % list_file)
		print("@@style done")
		quit(1)
		return
	var paths := handle.get_as_text().split("\n", false)
	handle.close()
	# The tree runs from the first frame: before it, a node added to the root is not inside it and gets no theme.
	await process_frame
	for raw in paths:
		var path := raw.strip_edges()
		if path == "":
			continue
		var packed := load(path) as PackedScene
		if packed == null:
			print("@@style error %s|cannot load it as a scene" % path)
			continue
		if not _has_control(packed.get_state(), 0):
			continue
		var scene := packed.instantiate()
		if scene == null:
			print("@@style error %s|the scene cannot be instantiated" % path)
			continue
		root.add_child(scene)
		await process_frame
		if not is_instance_valid(scene) or not scene.is_inside_tree():
			print("@@style error %s|the scene freed or removed itself in its first frame" % path)
			continue
		_report(path, scene)
		scene.free()
	print("@@style done")
	quit(0)


# Whether a scene has a Control: its own nodes, the scene it inherits, and the scenes it instances (8 levels deep).
func _has_control(state: SceneState, depth: int) -> bool:
	if state == null or depth > 8:
		return false
	for i in state.get_node_count():
		var type := state.get_node_type(i)
		if type != StringName() and ClassDB.class_exists(type) and ClassDB.is_parent_class(type, "Control"):
			return true
		var instance := state.get_node_instance(i)
		if instance != null and _has_control(instance.get_state(), depth + 1):
			return true
	return _has_control(state.get_base_scene_state(), depth + 1)


func _report(path: String, scene: Node) -> void:
	var seen := {}
	var nodes: Array = scene.find_children("*", "", true, true)
	nodes.push_front(scene)
	for node in nodes:
		if not (node is Control or node is Window):
			continue
		var types := _types(node)
		var names := {}
		for theme in _themes(node):
			for type in types:
				for name in theme.get_stylebox_list(type):
					names[name] = true
		for name in names:
			if _never_drawn(node, name):
				continue
			if node.has_theme_stylebox(name):
				_emit(path, scene, node, node, types, name, seen)
		# A tooltip is a PopupPanel of variation TooltipPanel that Godot adds under the control when it shows: one is added
		# here the same way, so the box comes from the same Themes.
		if node is Control and (node as Control).tooltip_text != "":
			var tip := PopupPanel.new()
			tip.theme_type_variation = &"TooltipPanel"
			node.add_child(tip)
			_emit(path, scene, node, tip, _types(tip), &"panel", seen)
			node.remove_child(tip)
			tip.free()


# The theme types a node's boxes are looked up under: its type variation, then its class and parent classes.
func _types(node: Node) -> Array[StringName]:
	var types: Array[StringName] = []
	var variation: StringName = node.theme_type_variation
	if variation != StringName():
		types.append(variation)
	var cls := StringName(node.get_class())
	while cls != StringName() and cls != &"Node" and cls != &"CanvasItem" and cls != &"Viewport":
		types.append(cls)
		cls = ClassDB.get_parent_class(cls)
	return types


# Godot's default theme, the project Theme and the Themes of the node and its parents.
func _themes(node: Node) -> Array[Theme]:
	var themes: Array[Theme] = [ThemeDB.get_default_theme()]
	if ThemeDB.get_project_theme() != null:
		themes.append(ThemeDB.get_project_theme())
	var up: Node = node
	while up != null:
		if (up is Control or up is Window) and up.theme != null:
			themes.append(up.theme)
		up = up.get_parent()
	return themes


# A style the node never draws: a focus box on a Control that cannot take focus (a Label by default), a ScrollContainer's
# focus without draw_focus_border, a window border on a borderless Window (every Popup).
func _never_drawn(node: Node, name: StringName) -> bool:
	if node is Control and String(name).contains("focus"):
		if (node as Control).focus_mode == Control.FOCUS_NONE:
			return true
		if node is ScrollContainer and name == &"focus" and not (node as ScrollContainer).draw_focus_border:
			return true
	return node is Window and String(name).begins_with("embedded_") and (node as Window).borderless


func _emit(path: String, scene: Node, at: Node, node: Node, types: Array[StringName], name: StringName, seen: Dictionary) -> void:
	var default_theme := ThemeDB.get_default_theme()
	var box: StyleBox = node.get_theme_stylebox(name)
	if box == null:
		return
	var source: String = box.resource_path
	# A box local to the scene is a copy without a path: its file's own section is judged instead.
	if source == "" and box.resource_local_to_scene:
		return
	if source == "":
		source = "code"
		for type in types:
			if default_theme.has_stylebox(name, type) and default_theme.get_stylebox(name, type) == box:
				source = "default"
				break
	var chain := ",".join(types.map(func(t: StringName) -> String: return String(t)))
	var key := "%s|%s|%s|%d" % [chain, name, source, box.get_instance_id()]
	if seen.has(key):
		return
	seen[key] = true
	print("@@style %s|%s|%s|%s|%s|%s|%s|%s" % [path, node.get_class(), chain, name, box.get_class(), source, _values(box), scene.get_path_to(at)])


# "<radii>|<borders>|<shadow>|<aa>|<skew>|<texture>" for the line above.
func _values(box: StyleBox) -> String:
	if box is StyleBoxFlat:
		var flat := box as StyleBoxFlat
		var shadow := flat.shadow_size if flat.shadow_color.a > 0.0 else 0
		return "%d,%d,%d,%d|%d,%d,%d,%d|%d|%d|%d|" % [flat.corner_radius_top_left, flat.corner_radius_top_right,
			flat.corner_radius_bottom_right, flat.corner_radius_bottom_left, flat.border_width_left, flat.border_width_top,
			flat.border_width_right, flat.border_width_bottom, shadow, 1 if flat.anti_aliasing else 0,
			0 if flat.skew.is_zero_approx() else 1]
	var texture := ""
	if box is StyleBoxTexture and (box as StyleBoxTexture).texture != null:
		var tex := (box as StyleBoxTexture).texture
		if tex is AtlasTexture and (tex as AtlasTexture).atlas != null:
			tex = (tex as AtlasTexture).atlas
		texture = tex.resource_path
	return "0,0,0,0|0,0,0,0|0|0|0|%s" % texture
