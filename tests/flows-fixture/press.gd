extends Control
# Buttons a player can press and buttons they cannot, for the press step of the flows runner: each counts its presses in
# "pressed" by name. The pause panel starts hidden, as when the key that opens it is broken.

var pressed := {}
var stats := {"hp": 3}
var health := 5
var nothing: Node = null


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
	var cover := ColorRect.new()
	cover.name = "Cover"
	cover.position = Vector2(230, 110)
	cover.size = Vector2(200, 60)
	add_child(cover)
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


func open_window() -> void:
	var window := Window.new()
	window.name = "Dialog"
	window.position = Vector2i(500, 400)
	window.size = Vector2i(300, 150)
	add_child(window)
	_button("InWindow", window, Vector2(20, 20))


func _button(title: String, parent: Node, at: Vector2) -> Button:
	var button := Button.new()
	button.name = title
	button.text = title
	button.position = at
	button.size = Vector2(120, 40)
	button.pressed.connect(func() -> void: pressed[title] = int(pressed.get(title, 0)) + 1)
	parent.add_child(button)
	return button
