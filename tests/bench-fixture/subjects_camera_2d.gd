# bench -Expect's 2D scene seen through a Camera2D, for the headless window, which is 64x64 and which a camera lays its
# view out for: the count must be the player's 320x180 window's. Cards are group "card", 10x10.
# - By default the camera is at (1000, 1000), zoomed in 2x (the world from 920 to 1080 across): cards 60 and 40 px left
#   of it are drawn, one 90 px right (on screen without the zoom) and one 300 px right are not; a card on a CanvasLayer is
#   drawn; on a layer that follows the camera, offset 100 px, cards at 880 and 900 are brought on screen and one at 1060
#   is pushed off: 5 of 8.
# - --top-left: the camera is anchored top-left at (1000, 1000), zoomed in 2x (the world from 1000 to 1160 across): cards
#   at 1010, 1100 and 1140 are drawn, at 980 and 1170 are not: 3 of 5.
# - --at-limit: the camera is at (100, 90) with limits at 0 on the left and top, so the window shows 0 to 320: cards at
#   5, 250 and 300 are drawn, at 330 is not: 3 of 4.
extends Node2D


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var camera := Camera2D.new()
	add_child(camera)
	if args.has("--top-left"):
		camera.anchor_mode = Camera2D.ANCHOR_MODE_FIXED_TOP_LEFT
		camera.position = Vector2(1000, 1000)
		camera.zoom = Vector2(2, 2)
		for x in [980, 1010, 1100, 1140, 1170]:
			_card(self, Vector2(x, 1000))
	elif args.has("--at-limit"):
		camera.position = Vector2(100, 90)
		camera.limit_left = 0
		camera.limit_top = 0
		for x in [5, 250, 300, 330]:
			_card(self, Vector2(x, 90))
	else:
		camera.position = Vector2(1000, 1000)
		camera.zoom = Vector2(2, 2)
		for x in [940, 960, 1090, 1300]:
			_card(self, Vector2(x, 1000))
		var layer := CanvasLayer.new()
		add_child(layer)
		_card(layer, Vector2(10, 10))
		var following := CanvasLayer.new()
		following.follow_viewport_enabled = true
		following.offset = Vector2(100, 0)
		add_child(following)
		for x in [880, 900, 1060]:
			_card(following, Vector2(x, 1000))
	camera.make_current()


func _card(parent: Node, where: Vector2) -> ColorRect:
	var card := ColorRect.new()
	card.size = Vector2(10, 10)
	card.position = where
	card.add_to_group("card")
	parent.add_child(card)
	return card
