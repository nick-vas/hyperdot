# What the "keys" flows read: a number, a vector, a colour, lists and a dictionary.
extends Control

var score := 3
var pos := Vector2(3, 4)
var tint := Color(1, 0.5, 0)
var slots := [1, 2]
var ground := Plane(0, 1, 0, 2)
var weights := PackedFloat32Array([0.5, 1])
var bag := { "gems": 3 }
var frames := 0


func _physics_process(_delta: float) -> void:
	frames += 1


func add(points: int) -> void:
	score += points
