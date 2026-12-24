# What the "keys" flows read: a number, a vector, a colour, lists and a dictionary.
extends Control

var score := 3
var pos := Vector2(3, 4)
var tint := Color(1, 0.5, 0)
var slots := [1, 2]
var ids: Array[int] = [1, 2]
var names: Array[String] = ["a"]
var path := PackedVector2Array([Vector2(1, 2)])
var cell := Vector2i(1, 2)
var none := Vector2.INF
var big := 1000000
var label := "one"
var coins := "12 coins, -3 lives, 1.5x"
var capped := 1:
	set(value):
		capped = mini(value, 10)
var ground := Plane(0, 1, 0, 2)
var weights := PackedFloat32Array([0.5, 1])
var fruit: Array[String] = ["banana", "kiwi"]
var counts := PackedInt32Array([12, 30])
var bag := { "gems": 3 }
var frames := 0


func _physics_process(_delta: float) -> void:
	frames += 1


func add(points: int) -> void:
	score += points
