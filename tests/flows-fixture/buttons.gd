extends Control
## The ways a button can and cannot be clicked. Each button counts what a click runs: button_down, button_up, pressed and toggled.
## test/flows/press holds flows that press them; test/flows/vacuous holds flows that must not pass (Test-Flows.ps1).

var downs := 0
var ups := 0
var presses := 0
var toggles := 0
var last := ""
var bag := { "coins": 1 }
## True: a node that handles every mouse click in _input, before the interface sees it (a tutorial overlay, a drag camera).
var eat_clicks := false
## Where the mouse is when the scene starts: (0, 0), whatever the flow before it clicked.
var mouse_at_start := Vector2.INF


func _ready() -> void:
	set_anchors_preset(PRESET_FULL_RECT)
	mouse_at_start = get_global_mouse_position()
	# Round art in a corner of its picture: only the left third takes a click, so its centre does not.
	var mask := BitMap.new()
	mask.create(Vector2i(60, 60))
	mask.set_bit_rect(Rect2i(0, 0, 20, 60), true)
	var masked := TextureButton.new()
	masked.name = "Masked"
	masked.texture_normal = ImageTexture.create_from_image(Image.create(60, 60, false, Image.FORMAT_RGBA8))
	masked.texture_click_mask = mask
	masked.position = Vector2(300, 100)
	masked.pressed.connect(func() -> void: presses += 1)
	add_child(masked)
	_button("Play", self, Vector2(40, 40))
	var mute := _button("Mute", self, Vector2(40, 100))
	mute.toggle_mode = true
	_button("Buy", self, Vector2(40, 160)).disabled = true
	_button("Context", self, Vector2(40, 220)).button_mask = MOUSE_BUTTON_MASK_RIGHT
	_button("Nothing", self, Vector2(40, 280)).button_mask = 0
	var tilted := _button("Tilted", self, Vector2(400, 40))
	tilted.rotation = 0.6
	tilted.scale = Vector2(0.5, 1.5)
	_button("Outside", self, Vector2(4000, 40))
	_button("Badge", self, Vector2(40, 340))
	_cover("Icon", Rect2(40, 340, 160, 40)).mouse_filter = MOUSE_FILTER_IGNORE
	_button("Covered", self, Vector2(40, 400))
	_cover("Fade", Rect2(0, 390, 300, 60))
	# A pause menu that is still hidden, as when the key that opens it is broken.
	var pause := Panel.new()
	pause.name = "Pause"
	pause.position = Vector2(400, 200)
	pause.size = Vector2(300, 200)
	add_child(pause)
	_button("Resume", pause, Vector2(20, 20))
	pause.hide()
	var layer := CanvasLayer.new()
	layer.name = "Layer"
	add_child(layer)
	_button("OnLayer", layer, Vector2(400, 420))
	layer.hide()
	# A list longer than its box: Row9 is below the fold until the list scrolls.
	var list := ScrollContainer.new()
	list.name = "List"
	list.position = Vector2(800, 40)
	list.size = Vector2(200, 120)
	add_child(list)
	var rows := VBoxContainer.new()
	rows.name = "Rows"
	list.add_child(rows)
	for i in 10:
		_button("Row%d" % i, rows, Vector2.ZERO)
	# A hidden menu whose container places its buttons only once it shows; Close frees the whole menu.
	var menu := CenterContainer.new()
	menu.name = "Menu"
	menu.position = Vector2(500, 560)
	menu.hide()
	add_child(menu)
	var column := VBoxContainer.new()
	column.name = "Column"
	menu.add_child(column)
	_button("First", column, Vector2.ZERO)
	_button("Close", column, Vector2.ZERO).pressed.connect(menu.queue_free)
	# A button on a screen inside the game's world: a SubViewport that no container shows.
	var screen := SubViewport.new()
	screen.name = "Screen"
	add_child(screen)
	_button("InWorld", screen, Vector2.ZERO)
	_button("Ghost", self, Vector2(400, 100)).mouse_filter = MOUSE_FILTER_IGNORE
	# A material whose uniform nobody has set, and a dictionary, for the set steps.
	var shader := Shader.new()
	shader.code = "shader_type canvas_item;\nuniform float glow = 0.5;"
	var shaded := ShaderMaterial.new()
	shaded.shader = shader
	material = shaded
	# A button in a SubViewport, drawn at half size by its container.
	var box := SubViewportContainer.new()
	box.name = "Box"
	box.position = Vector2(800, 300)
	box.size = Vector2(400, 200)
	box.stretch = true
	box.stretch_shrink = 2
	add_child(box)
	var view := SubViewport.new()
	view.name = "View"
	box.add_child(view)
	_button("Inner", view, Vector2(20, 20))
	# A dialog window inside the game's window.
	var dialog := Window.new()
	dialog.name = "Dialog"
	dialog.visible = false
	dialog.position = Vector2i(300, 500)
	dialog.size = Vector2i(300, 150)
	add_child(dialog)
	_button("Ok", dialog, Vector2(20, 20))
	# A button that frees itself, as one that closes its own menu does.
	var closing := _button("Closing", self, Vector2(400, 480))
	closing.pressed.connect(closing.queue_free)


func _button(title: String, parent: Node, at: Vector2) -> Button:
	var button := Button.new()
	button.name = title
	button.text = title
	button.position = at
	button.custom_minimum_size = Vector2(160, 40)
	button.button_down.connect(func() -> void: downs += 1)
	button.button_up.connect(func() -> void: ups += 1)
	button.toggled.connect(func(_on: bool) -> void: toggles += 1)
	button.pressed.connect(func() -> void:
		presses += 1
		last = title)
	parent.add_child(button)
	return button


func _cover(title: String, rect: Rect2) -> ColorRect:
	var cover := ColorRect.new()
	cover.name = title
	cover.position = rect.position
	cover.size = rect.size
	add_child(cover)
	return cover


func _input(event: InputEvent) -> void:
	if eat_clicks and event is InputEventMouseButton:
		get_viewport().set_input_as_handled()


func pause() -> void:
	get_tree().paused = true


func open_dialog_over(title: String) -> void:
	var dialog := get_node("Dialog") as Window
	dialog.position = Vector2i((get_node(title) as Control).position) - Vector2i(10, 10)
	dialog.show()
