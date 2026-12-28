extends Node


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--soak-role="):
			# A slow start: the bots are refused at first and must try again.
			if arg == "--soak-role=server" and "--late-server" in OS.get_cmdline_user_args():
				await get_tree().create_timer(2.5).timeout
			add_child(load("res://tools/bot.gd").new())
			return
