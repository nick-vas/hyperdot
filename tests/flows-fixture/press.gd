extends Control
# Buttons a player can press and buttons they cannot, for the press step of the flows runner: each counts its presses in
# "pressed" by name. The pause panel starts hidden, as when the key that opens it is broken.

var pressed := {}
var stats := {"hp": 3}
var health := 5
var nothing: Node = null
var mouse_at_start := Vector2.INF


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_button("Plain", self, Vector2(40, 40))
	_button("Disabled", self, Vector2(40, 120)).disabled = true
	_button("Offscreen", self, Vector2(4000, 40))
	_button("Ignored", self, Vector2(40, 200)).mouse_filter = Control.MOUSE_FILTER_IGNORE
	var icon := _button("WithLabel", self, Vector2(40, 280))
	var label := Label.new()
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	icon.add_child(label)
	var flat := _button("NoArea", self, Vector2(40, 360))
	flat.custom_minimum_size = Vector2.ZERO
	flat.text = ""
	flat.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	flat.size = Vector2.ZERO
	var right := _button("RightOnly", self, Vector2(40, 440))
	right.button_mask = MOUSE_BUTTON_MASK_RIGHT
	_button("Toggle", self, Vector2(240, 40)).toggle_mode = true
	_button("Covered", self, Vector2(240, 120))
	add_child(_cover("Cover", Vector2(230, 110), Vector2(200, 60)))
	var panel := Panel.new()
	panel.name = "PausePanel"
	panel.position = Vector2(440, 40)
	panel.size = Vector2(200, 100)
	panel.hide()
	add_child(panel)
	_button("Resume", panel, Vector2(20, 20))
	var layer := CanvasLayer.new()
	layer.name = "Hud"
	layer.offset = Vector2(400, 200)
	layer.scale = Vector2(1.5, 1.5)
	add_child(layer)
	_button("InLayer", layer, Vector2(20, 20))
	var box := SubViewportContainer.new()
	box.name = "Box"
	box.position = Vector2(700, 40)
	box.size = Vector2(300, 200)
	box.stretch = true
	box.stretch_shrink = 2
	add_child(box)
	var view := SubViewport.new()
	view.name = "View"
	box.add_child(view)
	_button("InBox", view, Vector2(10, 40))
	var screen := SubViewport.new()
	screen.name = "Screen"
	add_child(screen)
	_button("OnScreen", screen, Vector2(10, 10))
	var leave := _button("Leave", self, Vector2(240, 280))
	leave.pressed.connect(leave.queue_free)
	var pause := _button("Pause", self, Vector2(240, 360))
	pause.pressed.connect(func() -> void: get_tree().paused = true)
	_button("ChildOnTop", self, Vector2(240, 440)).add_child(_cover("Lid", Vector2.ZERO, Vector2(120, 40)))
	_button("NeverRuns", self, Vector2(240, 520)).process_mode = Node.PROCESS_MODE_DISABLED
	var leaves := _button("LeavesEarly", self, Vector2(240, 600))
	leaves.button_down.connect(func() -> void: remove_child(leaves))
	tree_exiting.connect(func() -> void:
		if is_instance_valid(leaves) and not leaves.is_inside_tree():
			leaves.queue_free())
	# A sub-viewport with a resolution of its own, 3 times what its container shows.
	var wide := SubViewportContainer.new()
	wide.name = "Wide"
	wide.position = Vector2(700, 300)
	wide.size = Vector2(300, 200)
	wide.stretch = true
	add_child(wide)
	var wide_view := SubViewport.new()
	wide_view.name = "View"
	wide_view.size_2d_override = Vector2i(900, 600)
	wide_view.size_2d_override_stretch = true
	wide.add_child(wide_view)
	_button("InWide", wide_view, Vector2(400, 300))
	_button("InWideCovered", wide_view, Vector2(30, 30))
	add_child(_cover("Curtain", Vector2(700, 300), Vector2(60, 40)))
	# Only its left third takes a click.
	var mask := BitMap.new()
	mask.create(Vector2i(60, 60))
	mask.set_bit_rect(Rect2i(0, 0, 20, 60), true)
	var masked := TextureButton.new()
	masked.name = "Masked"
	masked.texture_normal = ImageTexture.create_from_image(Image.create(60, 60, false, Image.FORMAT_RGBA8))
	masked.texture_click_mask = mask
	masked.position = Vector2(40, 520)
	masked.pressed.connect(func() -> void: pressed["Masked"] = 1)
	add_child(masked)
	var shader := Shader.new()
	shader.code = "shader_type canvas_item; uniform float k = 0.0; void fragment() { COLOR.a = k; }"
	material = ShaderMaterial.new()
	(material as ShaderMaterial).shader = shader
	mouse_at_start = get_global_mouse_position()


func open_window() -> void:
	var window := Window.new()
	window.name = "Dialog"
	window.position = Vector2i(500, 400)
	window.size = Vector2i(300, 150)
	add_child(window)
	_button("InWindow", window, Vector2(20, 20))
	# A dialog opened from the dialog: the root draws both, so its place does not count from the first one's.
	var second := Window.new()
	second.name = "Sure"
	second.position = Vector2i(850, 500)
	second.size = Vector2i(200, 100)
	window.add_child(second)
	_button("InSecond", second, Vector2(20, 20))


func open_question() -> void:
	var question := ConfirmationDialog.new()
	question.name = "Question"
	add_child(question)
	question.popup(Rect2i(500, 300, 300, 150))


func _cover(title: String, at: Vector2, area: Vector2) -> ColorRect:
	var cover := ColorRect.new()
	cover.name = title
	cover.position = at
	cover.size = area
	return cover


func _button(title: String, parent: Node, at: Vector2) -> Button:
	var button := Button.new()
	button.name = title
	button.text = title
	button.position = at
	button.size = Vector2(120, 40)
	button.pressed.connect(func() -> void: pressed[title] = int(pressed.get(title, 0)) + 1)
	parent.add_child(button)
	return button
