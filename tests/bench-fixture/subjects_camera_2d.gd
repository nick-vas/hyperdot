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
# - --small-room: limits 0 to 200 across and 0 to 120 down, smaller than the window, which Godot centres on the room (the
#   window shows -60 to 260): cards at -50 and 250 are drawn, at 270 is not: 2 of 3.
# - --offset: as --at-limit with an offset of 40 to the right, added after the limits (the window shows 40 to 360): cards
#   at 50, 340 and 350 are drawn, at 20 and 365 are not: 3 of 5.
# - --parallax: the camera is at (1000, 1000) and every card is on a layer that follows it at half scale, which the
#   renderer scales about the window's centre, so the window shows 680 to 1320 across: cards at 700 and 1300 are drawn,
#   at 650 and 1400 are not (and none would be scaled about the origin, nor unscaled): 2 of 4.
# - --teleport: the camera and a card under it jump between x 0 and 3000 every frame, without position smoothing (with
#   rotation smoothing, which does not delay a move): the card is always drawn (the view must be where the camera is
#   this frame, not the last): 1 of 1.
# - --minimap: a HUD layer holds a SubViewportContainer whose SubViewport has its own camera at (1000, 1000) and a card
#   there: drawn, placed by the SubViewport's camera, not the layer's: 1 of 1.
extends Node2D

var _jumper: Node2D
var _frames := 0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var camera := Camera2D.new()
	if args.has("--teleport"):
		_jumper = Node2D.new()
		add_child(_jumper)
		_jumper.add_child(camera)
		camera.rotation_smoothing_enabled = true
		_card(_jumper, Vector2(-5, -5))
	else:
		add_child(camera)
	if args.has("--minimap"):
		var hud := CanvasLayer.new()
		add_child(hud)
		var box := SubViewportContainer.new()
		box.stretch = true
		box.size = Vector2(320, 180)
		hud.add_child(box)
		var minimap := SubViewport.new()
		minimap.size = Vector2i(320, 180)
		box.add_child(minimap)
		var minimap_camera := Camera2D.new()
		minimap_camera.position = Vector2(1000, 1000)
		minimap.add_child(minimap_camera)
		minimap_camera.make_current()
		_card(minimap, Vector2(1000, 1000))
	elif args.has("--teleport"):
		pass
	elif args.has("--top-left"):
		camera.anchor_mode = Camera2D.ANCHOR_MODE_FIXED_TOP_LEFT
		camera.position = Vector2(1000, 1000)
		camera.zoom = Vector2(2, 2)
		for x in [980, 1010, 1100, 1140, 1170]:
			_card(self, Vector2(x, 1000))
	elif args.has("--small-room"):
		camera.position = Vector2(150, 100)
		camera.limit_left = 0
		camera.limit_top = 0
		camera.limit_right = 200
		camera.limit_bottom = 120
		for x in [-50, 250, 270]:
			_card(self, Vector2(x, 60))
	elif args.has("--offset"):
		camera.position = Vector2(100, 90)
		camera.offset = Vector2(40, 0)
		camera.limit_left = 0
		camera.limit_top = 0
		for x in [20, 50, 340, 350, 365]:
			_card(self, Vector2(x, 90))
	elif args.has("--parallax"):
		camera.position = Vector2(1000, 1000)
		var far := CanvasLayer.new()
		far.follow_viewport_enabled = true
		far.follow_viewport_scale = 0.5
		add_child(far)
		for x in [650, 700, 1300, 1400]:
			_card(far, Vector2(x, 1000))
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


func _process(_delta: float) -> void:
	if _jumper != null:
		_frames += 1
		_jumper.position.x = 3000.0 if _frames % 2 == 1 else 0.0


func _card(parent: Node, where: Vector2) -> ColorRect:
	var card := ColorRect.new()
	card.size = Vector2(10, 10)
	card.position = where
	card.add_to_group("card")
	parent.add_child(card)
	return card
