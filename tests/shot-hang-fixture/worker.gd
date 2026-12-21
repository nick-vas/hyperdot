# Deliberately broken: a worker thread that never ends, joined when the autoload leaves the tree, so Godot never finishes
# quitting. shot must keep its pictures and stop Godot a short grace after its last one (#461).
extends Node

var _thread := Thread.new()


func _ready() -> void:
	_thread.start(_work)


func _work() -> void:
	while true:
		OS.delay_msec(50)


func _exit_tree() -> void:
	_thread.wait_to_finish()
