# bench -Expect's 2D scene (320x180 viewport, no camera): two cards (group "card") drawn, one in the viewport and one on a
# CanvasLayer, and one for each way of being there but not drawn: off screen, hidden, faded out through its parent, on a
# canvas layer the viewport does not draw, and a plain Node2D whose only card is hidden; a body whose sprite is hidden (its
# collision shape draws nothing), a sprite without a texture, and a card outside the clip_contents Control it sits in. A
# triangle whose origin is off screen but whose shape reaches into it is drawn: 3 drawn of 11.
extends Node2D


func _ready() -> void:
	_card(self, Vector2(10, 10))
	var layer := CanvasLayer.new()
	add_child(layer)
	_card(layer, Vector2(100, 10))
	_card(self, Vector2(1000, 10))
	_card(self, Vector2(10, 100)).visible = false
	var faded := Node2D.new()
	faded.modulate.a = 0.0
	add_child(faded)
	_card(faded, Vector2(60, 100))
	_card(self, Vector2(120, 100)).visibility_layer = 2
	get_viewport().canvas_cull_mask = 1
	var holder := Node2D.new()
	holder.position = Vector2(200, 100)
	holder.add_to_group("card")
	add_child(holder)
	var hidden := ColorRect.new()
	hidden.size = Vector2(20, 20)
	hidden.visible = false
	holder.add_child(hidden)
	var body := CharacterBody2D.new()
	body.position = Vector2(200, 10)
	body.add_to_group("card")
	add_child(body)
	var shape := CollisionShape2D.new()
	shape.shape = RectangleShape2D.new()
	body.add_child(shape)
	var hair := Sprite2D.new()
	hair.texture = PlaceholderTexture2D.new()
	hair.visible = false
	body.add_child(hair)
	var bare := Sprite2D.new()
	bare.position = Vector2(250, 10)
	bare.add_to_group("card")
	add_child(bare)
	var clip := Control.new()
	clip.position = Vector2(10, 140)
	clip.size = Vector2(20, 20)
	clip.clip_contents = true
	add_child(clip)
	_card(clip, Vector2(40, 0))
	var triangle := Polygon2D.new()
	triangle.position = Vector2(-50, 50)
	triangle.polygon = PackedVector2Array([Vector2(40, 0), Vector2(80, 0), Vector2(80, 20)])
	triangle.add_to_group("card")
	add_child(triangle)


func _card(parent: Node, where: Vector2) -> ColorRect:
	var card := ColorRect.new()
	card.size = Vector2(20, 30)
	card.position = where
	card.add_to_group("card")
	parent.add_child(card)
	return card
