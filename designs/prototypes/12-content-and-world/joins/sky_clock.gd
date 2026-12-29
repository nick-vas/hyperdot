## Joins Sky3D to the kit: a child of the Sky3D node. It gives Sky3D the kit's wind, holds the clock at --hour=<n> for
## `shot`, and reports the hour as a monitor so `-Expect monitor:sky/hour=<n>` fails a picture taken at the wrong time.
extends Node

@onready var sky: Node = get_parent()


func _ready() -> void:
	# After Sky3D's own _ready, which starts its clock: a child's _ready comes first.
	if not sky.is_node_ready():
		await sky.ready
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--hour="):
			sky.pause()
			sky.current_time = argument.trim_prefix("--hour=").to_float()
	Performance.add_custom_monitor(&"sky/hour", func() -> float: return snappedf(sky.current_time, 0.01))


func _process(_delta: float) -> void:
	# wind.gd says where the wind blows to, Sky3D where it comes from.
	var wind := get_node_or_null(^"/root/Wind")
	if wind != null:
		sky.wind_speed = wind.strength
		sky.wind_direction = wrapf(deg_to_rad(wind.direction_degrees + 180.0), -PI, PI)


func _exit_tree() -> void:
	Performance.remove_custom_monitor(&"sky/hour")
