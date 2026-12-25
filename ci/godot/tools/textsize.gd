# The textsize runner's Godot side: the size of every visible text on each scene, in real pixels on a given window
# (the Steam Deck's 1280x800 by default), run headless.
#   godot --headless --path <project> -s textsize.gd -- --scenes=res://a.tscn,res://b.tscn --resolutions=1280x800 [--min=9] [--want=12]
#     [--subtitle-group=subtitles] [--subtitle-min=28] [--subtitle-want=46] [--autoloads=1|0|Hud,Subtitles]
# Headless Godot's window takes the size it is given, so the stretch scale is read from it. Text height is measured from the font's
# own outlines: "H" (capitals) and "x" at the scaled size, which matched screenshots within 1 px on Godot 4.7.2.
# Text in the subtitle group (a control in it, or inside a node in it, hidden or not: subtitles are hidden between lines)
# also has a subtitle size, given at 1080p and scaled with the window's height: under --subtitle-min fails, under
# --subtitle-want warns.
# Prints, per resolution:
#   @@textsize-scale <WxH> <scale>
#   @@textsize-cutoff <WxH> <base WxH>              (integer scale mode on a window smaller than the base: drawn 1:1, cut off)
#   @@textsize <WxH>|<scene>|<node>|<font size>|<em px>|<cap px>|<x px>|<FAIL|WARN|ok>
#   @@textsize-subtitle <WxH>|<scene>|<node>|<font size>|<em px>|<cap px>|<min px>|<want px>|<FAIL|WARN|ok>
#   @@textsize-runtime <scene, or autoloads>|<settings before>|<settings now>   (it changed the window's scale settings)
#   @@textsize-seen <WxH>|<scene>|<texts measured>|<texts hidden>|<1: a screen that shows nothing>
#   @@textsize-error <scene>|<message>
# <scene> is "autoload <name>" for the text of the game's autoloads, measured with every scene.
extends SceneTree

const TextFonts = preload("text_fonts.gd")
const StandIn = preload("stand_in.gd")

const TEXT_CONTROLS := ["Label", "Button", "LineEdit", "RichTextLabel", "TextEdit", "OptionButton", "CheckBox", "CheckButton", "LinkButton", "MenuButton", "SpinBox"]

var _opt := {}
var _min_px := 9.0
var _want_px := 12.0
var _subtitle_group := &"subtitles"
var _subtitle_min := 28.0
var _subtitle_want := 46.0
var _printed := {}
var _scenes: PackedStringArray
var _resolutions: PackedStringArray
var _own_scale := ""


func _initialize() -> void:
	StandIn.add(self)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--") and arg.contains("="):
			_opt[arg.get_slice("=", 0).trim_prefix("--")] = arg.substr(arg.find("=") + 1)
	_min_px = float(_opt.get("min", "9"))
	_want_px = float(_opt.get("want", "12"))
	_subtitle_group = StringName(str(_opt.get("subtitle-group", "subtitles")))
	_subtitle_min = float(_opt.get("subtitle-min", "28"))
	_subtitle_want = float(_opt.get("subtitle-want", "46"))
	_scenes = str(_opt.get("scenes", ProjectSettings.get_setting("application/run/main_scene", ""))).split(",", false)
	_resolutions = str(_opt.get("resolutions", "1280x800")).split(",", false)
	# The scale settings as the project has them: the autoloads' _ready, which may apply a saved UI scale, has not run yet.
	_own_scale = _scale_text()
	# Headless the window has no size of its own; from here an autoload's _ready sees the first one (Godot 4.8; older ones ignore
	# it, and the game hears of the size through size_changed only).
	if not _resolutions.is_empty():
		DisplayServer.window_set_size(_window_size(_resolutions[0]))
	_run.call_deferred()


func _window_size(res: String) -> Vector2i:
	return Vector2i(int(res.get_slice("x", 0)), int(res.get_slice("x", 1)))


func _run() -> void:
	# The window takes a size only once the tree runs.
	await process_frame
	for res in _resolutions:
		var window := Vector2(_window_size(res))
		root.size = Vector2i(window)
		await process_frame
		var started := _scale_settings()
		if _scale_text() != _own_scale:
			print("@@textsize-runtime autoloads|%s|%s" % [_own_scale, _scale_text()])
		print("@@textsize-scale %s %.4f" % [res, stretch_scale()])
		var base := root.content_scale_size
		if root.content_scale_stretch == Window.CONTENT_SCALE_STRETCH_INTEGER and root.content_scale_mode != Window.CONTENT_SCALE_MODE_DISABLED \
				and (base.x > window.x or base.y > window.y):
			print("@@textsize-cutoff %s %dx%d" % [res, base.x, base.y])
		for path in _scenes:
			var packed := load(path) as PackedScene
			if packed == null:
				print("@@textsize-error %s|cannot be loaded" % path)
				continue
			var before := _scale_text()
			var scene := packed.instantiate()
			root.add_child(scene)
			await process_frame   # _ready may set text, fonts or theme overrides
			if _scale_text() != before:
				print("@@textsize-runtime %s|%s|%s" % [path, before, _scale_text()])
			_measure(res, window, path, scene, _is_blank_screen(scene))
			for autoload in _autoloads():
				_measure(res, window, "autoload %s" % autoload.name, autoload, false)
			scene.queue_free()
			await process_frame
			# A scale this scene set is not the next one's: the result must not depend on the list's order.
			for property in started:
				root.set(property, started[property])
	print("@@textsize done")
	quit(0)


# Every text under a node, on one window. An autoload is measured with each scene, and each of its lines printed once.
func _measure(res: String, window: Vector2, path: String, scene: Node, blank: bool) -> void:
	var s := stretch_scale()
	var sub_min := _subtitle_min * window.y / 1080.0   # a share of the screen's height, as at 1080p
	var sub_want := _subtitle_want * window.y / 1080.0
	var measured := 0
	var hidden := 0
	var stack: Array[Node] = [scene]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for child in n.get_children():
			stack.push_back(child)
		var c := n as Control
		if c == null or not TEXT_CONTROLS.has(c.get_class()):
			continue
		var subtitle := in_group(c, scene, _subtitle_group)
		if not subtitle and not c.is_visible_in_tree():
			hidden += 1
			continue
		measured += 1
		# The font it draws with, and the smallest one where it has several (BBCode).
		var drawn := TextFonts.base(c)
		var smallest := {}
		for run in TextFonts.runs(c):
			if smallest.is_empty() or run["size"] < smallest["size"]:
				smallest = run
		if not smallest.is_empty():
			drawn = smallest
		var font_size: int = drawn["size"]
		var font: Font = drawn["font"]
		var node_scale := c.get_global_transform_with_canvas().get_scale().y   # the node's own and its parents' scale
		var em := font_size * s * node_scale
		var cap := glyph_height(font, "H", em)
		var xh := glyph_height(font, "x", em)
		if subtitle:
			var sub_verdict := "FAIL" if em < sub_min else ("WARN" if em < sub_want else "ok")
			_print_once("@@textsize-subtitle %s|%s|%s|%d|%.2f|%.2f|%.2f|%.2f|%s" % [res, path, _path(scene, c), font_size, em, cap, sub_min, sub_want, sub_verdict])
			if not c.is_visible_in_tree():
				continue
		var verdict := "ok"
		if em < _min_px:
			verdict = "FAIL"   # the font size itself is under the minimum: fails under any reading of the rule
		elif cap < _min_px or em < _want_px:
			verdict = "WARN"   # capitals drawn under the minimum, or under the recommended size
		_print_once("@@textsize %s|%s|%s|%d|%.2f|%.2f|%.2f|%s" % [res, path, _path(scene, c), font_size, em, cap, xh, verdict])
	print("@@textsize-seen %s|%s|%d|%d|%d" % [res, path, measured, hidden, 1 if blank else 0])


func _print_once(line: String) -> void:
	if not _printed.has(line):
		_printed[line] = true
		print(line)


# The game's autoloads in the tree: a HUD, a pause menu or a subtitle box is often one, outside every scene (#477).
func _autoloads() -> Array[Node]:
	var nodes: Array[Node] = []
	var wanted := str(_opt.get("autoloads", "1"))
	if wanted != "0":
		for child in root.get_children():
			if ProjectSettings.has_setting("autoload/" + str(child.name)) and (wanted == "1" or wanted.split(",").has(str(child.name))):
				nodes.append(child)
	return nodes


# Whether a scene is a screen, UI from its root rather than a level that may have some, that shows nothing: a visible bar or
# icon beside a hidden prompt is a screen that was seen. Bare Controls, containers and Node2Ds draw nothing themselves.
static func _is_blank_screen(scene: Node) -> bool:
	if not (scene is Control or scene is CanvasLayer):
		return false
	var stack: Array[Node] = [scene]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for child in n.get_children():
			stack.push_back(child)
		var item := n as CanvasItem
		if item == null or not item.is_visible_in_tree():
			continue
		var bare := item.get_class() in ["Control", "Node2D"] or (item is Container and not item is PanelContainer)
		if not bare or item.has_method("_draw"):
			return false
	return true


# A node's path for a line whose fields are separated by "|".
static func _path(scene: Node, node: Node) -> String:
	return str(scene.get_path_to(node)).replace("|", "_")


func _scale_settings() -> Dictionary:
	var settings := {}
	for property in ["content_scale_factor", "content_scale_size", "content_scale_mode", "content_scale_aspect", "content_scale_stretch"]:
		settings[property] = root.get(property)
	return settings


# The window's scale settings in words, to say when the game changed them.
func _scale_text() -> String:
	return "scale factor %s, base size %dx%d, mode %s, aspect %s, scale mode %s" % [String.num(root.content_scale_factor, 3), root.content_scale_size.x,
		root.content_scale_size.y, ["disabled", "canvas_items", "viewport"][root.content_scale_mode],
		["ignore", "keep", "keep_width", "keep_height", "expand"][root.content_scale_aspect], ["fractional", "integer"][root.content_scale_stretch]]


# From the canvas to window pixels, as Godot scales it: by the project's stretch settings, or what the game made of them (a saved
# UI scale). Text height follows y.
func stretch_scale() -> float:
	return root.get_final_transform().get_scale().y


# The control, or one of its parents up to the scene's root, is in the group.
static func in_group(c: Node, scene: Node, group: StringName) -> bool:
	var n := c
	while n != null:
		if n.is_in_group(group):
			return true
		if n == scene:
			return false
		n = n.get_parent()
	return false


static func glyph_height(font: Font, ch: String, px: float) -> float:
	if font == null or font.get_rids().is_empty():
		return px
	var ts := TextServerManager.get_primary_interface()
	var rid: RID = font.get_rids()[0]
	var glyph := ts.font_get_glyph_index(rid, 100, ch.unicode_at(0), 0)
	return ts.font_get_glyph_size(rid, Vector2i(100, 0), glyph).y * px / 100.0
