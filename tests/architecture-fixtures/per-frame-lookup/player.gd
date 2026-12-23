extends Node2D

var count := 3
var score := 7
var _hud: Node

func _ready() -> void:
	_hud = get_node_or_null("Hud")
	%Label.text = "once"

func _process(_delta: float) -> void:
	get_node_or_null("Foo") # flagged
	get_node('Foo').visible = true # flagged
	%Label.text = "x" # flagged
	%"Health Bar".show() # flagged
	var bar = %Bar # flagged
	if visible and %Bar.visible: # flagged
		print(%Bar.name, 1) # flagged
	$Sprite.rotation += 0.1 # flagged
	$"Hud/Score".hide() # flagged
	$'Hud/Score'.hide() # flagged
	$"../Sibling".hide() # flagged
	get_tree().get_first_node_in_group("p") # flagged
	get_tree().get_nodes_in_group("p") # flagged
	find_children("*") # flagged
# a comment at the left margin does not end the function
	find_child("Foo") # flagged
	var text := "50% #1"; get_node("Foo") # flagged
	pass # was: get_node("X")
	print("call get_node to find it, or $Label or %Label")
	print('get_node("X")')
	print("""
get_node("X")
	%Label.text = "x"
""")
	var help := """
%Label
""".dedent()
	var padded := """
%d
""" %score
	var plain := "Controls (
WASD"
	print("a
b", get_node("A").name, "c") # flagged
	print(plain)
	%Label.text = help # flagged
	_hud.connect("ready", func():
		print(padded)
		%Label.text = "late") # flagged
	print(score
		%count)
	print("in", score
		if %Label.visible else %count) # flagged
	score = score %count
	score = (score + 1) %count
	score %=count
	print("%d" %score, "%s/%s" % [score, count])
	print("%d"
		%score)
	score = score \
		%count
	bar = \
		%Bar # flagged

func _physics_process(_d): get_node("A").x = 1 # flagged

func _input(_event: InputEvent) -> void: get_node("A").x = 1
