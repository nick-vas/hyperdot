# Resolves the StyleBoxes a game's UI draws with, for the art runner's shape check (#423, docs/art-checks.md): run by
# `hyperdot.ps1 test` when docs/STYLE.md has a Shapes table:
#   godot --headless --path <project> -s <this file> -- --art-list=<abs file with one res:// scene per line>
# A scene with no Control in it, its base scenes or the scenes it instances is skipped without being instantiated (read
# from its SceneState). Each other scene is added to the tree, so themes propagate, and every Control and Window the scene
# owns (hidden ones too: a menu shown later is still drawn; not the internal children a PopupPanel or a dialog makes for
# itself, which draw the Window's own box) reports each StyleBox it can draw: the names its class, its parent classes and
# its theme type variation have in Godot's default theme, the project Theme and the Themes of its parents. A Control with a
# tooltip also reports TooltipPanel/panel as the project Theme or the default theme gives it (a tooltip is only made when
# shown). A box local to the scene is a copy without a path: its file's own section is judged instead. Prints
#   @@style <scene>|<class>|<variation>|<name>|<box class>|<source>|<4 corner radii>|<4 border widths>|<shadow>|<aa>|<skew>|<texture>|<node>
# where source is the box's resource path (res://ui/theme.tres::StyleBoxFlat_x for one embedded in a file), "default" for
# a box of Godot's default theme, or "code" for one made in code; the radii, widths and shadow are pixels (the shadow 0
# when its colour is transparent), aa and skew 1 or 0, texture a StyleBoxTexture's (an AtlasTexture's sheet). One line per
# distinct box per class and name in a scene, at the first node that draws it. "@@style error <scene>|<why>" for a scene
# that cannot be measured, "@@style done" at the end. It always quits.
extends SceneTree


func _initialize() -> void:
	var list_file := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--art-list="):
			list_file = arg.substr("--art-list=".length())
	var handle := FileAccess.open(list_file, FileAccess.READ)
	if handle == null:
		print("@@style error %s|cannot read the list" % list_file)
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
	var default_theme := ThemeDB.get_default_theme()
	var seen := {}
	var nodes: Array = scene.find_children("*", "", true, true)
	nodes.push_front(scene)
	for control in nodes:
		if not (control is Control or control is Window):
			continue
		var types: Array[StringName] = []
		if control.theme_type_variation != StringName():
			types.append(control.theme_type_variation)
		var cls := StringName(control.get_class())
		while cls != StringName():
			types.append(cls)
			if cls == &"Control":
				break
			cls = ClassDB.get_parent_class(cls)
		var themes: Array[Theme] = [default_theme, ThemeDB.get_project_theme()]
		var up: Node = control
		if control is Control and (control as Control).tooltip_text != "":
			var project := ThemeDB.get_project_theme()
			var tip: StyleBox = project.get_stylebox(&"panel", &"TooltipPanel") if project != null and project.has_stylebox(&"panel", &"TooltipPanel") else default_theme.get_stylebox(&"panel", &"TooltipPanel")
			var tip_source := tip.resource_path if tip.resource_path != "" else ("default" if tip == default_theme.get_stylebox(&"panel", &"TooltipPanel") else "code")
			var tip_key := "TooltipPanel||panel|%s|%d" % [tip_source, tip.get_instance_id()]
			if not seen.has(tip_key):
				seen[tip_key] = true
				print("@@style %s|TooltipPanel||panel|%s|%s|%s|%s" % [path, tip.get_class(), tip_source, _values(tip), scene.get_path_to(control)])
		while up != null:
			if up is Control and (up as Control).theme != null:
				themes.append((up as Control).theme)
			elif up is Window and (up as Window).theme != null:
				themes.append((up as Window).theme)
			up = up.get_parent()
		var names := {}
		for theme in themes:
			if theme == null:
				continue
			for type in types:
				for name in theme.get_stylebox_list(type):
					names[name] = true
		for name in names:
			if not control.has_theme_stylebox(name):
				continue
			var box: StyleBox = control.get_theme_stylebox(name)
			if box == null:
				continue
			var source: String = box.resource_path
			if source == "" and box.resource_local_to_scene:
				continue
			if source == "":
				source = "code"
				for type in types:
					if default_theme.has_stylebox(name, type) and default_theme.get_stylebox(name, type) == box:
						source = "default"
						break
			var values := _values(box)
			var key := "%s|%s|%s|%s|%d" % [control.get_class(), control.theme_type_variation, name, source, box.get_instance_id()]
			if seen.has(key):
				continue
			seen[key] = true
			print("@@style %s|%s|%s|%s|%s|%s|%s|%s" % [path, control.get_class(), control.theme_type_variation, name, box.get_class(), source, values, scene.get_path_to(control)])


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
