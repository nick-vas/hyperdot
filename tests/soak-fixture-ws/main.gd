extends Node


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--soak-role="):
			add_child(load("res://tools/bot.gd").new())
			return
