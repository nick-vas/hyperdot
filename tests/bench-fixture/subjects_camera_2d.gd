# bench -Expect's 2D scene seen through a Camera2D far from the origin, zoomed in 2x (the 320x180 window shows 160x90 of
# the world from 920 to 1080 across): cards 60 and 40 px left of the camera and one on a CanvasLayer are drawn; one 90 px
# right (on screen without the zoom) and one 300 px right are not: 3 drawn of 5. A headless window is 64x64, which a
# camera centres on, where the left two would be off screen and the third on: the count must be the player's window's.
extends Node2D


func _ready() -> void:
	var camera := Camera2D.new()
	camera.position = Vector2(1000, 1000)
	camera.zoom = Vector2(2, 2)
	add_child(camera)
	camera.make_current()
	_card(self, Vector2(940, 1000))
	_card(self, Vector2(960, 1000))
	_card(self, Vector2(1090, 1000))
	_card(self, Vector2(1300, 1000))
	var layer := CanvasLayer.new()
	add_child(layer)
	_card(layer, Vector2(10, 10))


func _card(parent: Node, where: Vector2) -> ColorRect:
	var card := ColorRect.new()
	card.size = Vector2(10, 10)
	card.position = where
	card.add_to_group("card")
	parent.add_child(card)
	return card
