# A level a benchmark can lose (tests/Test-BenchScene.ps1): --to-menu sends the game to menu.tscn at once, --later in the
# measured run, --reload loads this scene again, --gone removes it,
# --in-viewport moves it into a SubViewport, --own-switch and --own-switch-menu replace it by hand without setting current_scene, --size=WxH sets the window as a settings autoload would.
extends Node2D

static var _reloaded := false


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg == "--to-menu":
			get_tree().change_scene_to_file.call_deferred("res://menu.tscn")
		elif arg == "--later":
			get_tree().create_timer(0.8).timeout.connect(func() -> void: get_tree().change_scene_to_file("res://menu.tscn"))
		elif arg == "--reload" and not _reloaded:
			_reloaded = true
			get_tree().create_timer(0.8).timeout.connect(func() -> void: get_tree().reload_current_scene())
		elif arg == "--in-viewport":
			_into_viewport.call_deferred()
		elif arg == "--own-switch" and not _reloaded:
			_reloaded = true
			get_tree().create_timer(0.8).timeout.connect(_own_switch.bind("res://moves_on.tscn"))
		elif arg == "--own-switch-menu":
			_own_switch.call_deferred("res://menu.tscn")
		elif arg == "--gone":
			queue_free()
		elif arg.begins_with("--size="):
			var parts := arg.trim_prefix("--size=").split("x")
			get_window().size = Vector2i(int(parts[0]), int(parts[1]))


func _into_viewport() -> void:
	var view := SubViewport.new()
	get_tree().root.add_child(view)
	reparent(view)


func _own_switch(path: String) -> void:
	get_tree().root.add_child((load(path) as PackedScene).instantiate())
	queue_free()
