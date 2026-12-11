# bench -Expect's 2D scene (320x180 viewport, no camera): two cards (group "card") drawn, one in the viewport and one on a
# CanvasLayer, and one for each way of being there but not drawn: off screen, hidden, faded out through its parent, on a
# canvas layer the viewport does not draw, and a plain Node2D whose only card is hidden.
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


func _card(parent: Node, where: Vector2) -> ColorRect:
	var card := ColorRect.new()
	card.size = Vector2(20, 30)
	card.position = where
	card.add_to_group("card")
	parent.add_child(card)
	return card
