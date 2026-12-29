extends Control

signal opened
signal bought(item: String, price: int)

var gold := 100
var loading := 2


func _ready() -> void:
	var texts := {"Start": _on_start, "Quit": func() -> void: pass, "Buy": _on_buy}
	var y := 0
	for text: String in texts:
		var button := Button.new()
		button.text = text
		button.position = Vector2(20, 20 + y)
		button.size = Vector2(200, 40)
		button.pressed.connect(texts[text])
		add_child(button)
		y += 60
	var twin := Button.new()
	twin.text = "Quit"
	twin.position = Vector2(400, 20)
	twin.size = Vector2(200, 40)
	add_child(twin)
	var label := Label.new()
	label.name = "Gold"
	label.text = "Gold: 100"
	label.position = Vector2(400, 200)
	add_child(label)
	# What stands on screen is SHOUT and the hint; what is faded out or not typed yet is not there.
	var loud := Label.new()
	loud.text = "Shout"
	loud.uppercase = true
	add_child(loud)
	var typed := Label.new()
	typed.text = "Once upon"
	typed.visible_characters = 0
	add_child(typed)
	var faded := Label.new()
	faded.text = "Faded"
	faded.modulate.a = 0.0
	add_child(faded)
	var field := LineEdit.new()
	field.placeholder_text = "Your name"
	field.position = Vector2(400, 400)
	add_child(field)
	var hidden := Button.new()
	hidden.text = "Secret"
	hidden.hide()
	add_child(hidden)
	# Two labels with one text that go one after the other.
	for i in 2:
		var busy := Label.new()
		busy.text = "Loading"
		busy.position = Vector2(400, 300 + 40 * i)
		add_child(busy)
		get_tree().create_timer(0.2 + 0.3 * i).timeout.connect(func() -> void:
			busy.free()
			loading -= 1)


func _on_start() -> void:
	opened.emit("more than it declares")


func _on_buy() -> void:
	await get_tree().create_timer(0.3).timeout
	gold -= 30
	$Gold.text = "Gold: %d" % gold
	bought.emit("potion", 30)
