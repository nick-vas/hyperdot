extends Control

var frames := 0


func _ready() -> void:
	# A flow never sees a setting an earlier one saved.
	if FileAccess.file_exists("user://opened"):
		$Back.color = Color.BLACK
	$Open.pressed.connect(func() -> void:
		$Options.visible = true
		FileAccess.open("user://opened", FileAccess.WRITE).store_string("1")
		get_tree().paused = true)


func _physics_process(_delta: float) -> void:
	frames += 1
