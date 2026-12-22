# What a game does around a picture (tests/Test-ShotFlow.ps1).
extends Node2D

var ticks := 0
var done := false


# Under a flag only: a monitor must not be registered twice.
func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			var number := int(arg.get_slice("=", 1))
			Performance.add_custom_monitor("fixture/seed", func() -> int: return number)


func _physics_process(_delta: float) -> void:
	ticks += 1


func countdown() -> void:
	ticks = 0
	get_tree().paused = true
	# Longer than -Wait 0.3, so it ends after the picture, and it must not end while the picture is measured.
	await get_tree().create_timer(0.6).timeout
	done = true
	get_tree().paused = false


func _next() -> Node:
	return (load("res://level.tscn") as PackedScene).instantiate()


# Scenes swapped by hand: no current_scene, and a scene that was made in code.
func swap() -> void:
	var next := _next()
	next.scene_file_path = ""
	next.name = "Swapped|In"
	get_tree().root.add_child(next)
	queue_free()


func later() -> void:
	await get_tree().create_timer(0.1).timeout
	get_tree().change_scene_to_file("res://level.tscn")


func leave() -> void:
	get_tree().quit()


func wrong() -> void:
	push_error("went wrong")
