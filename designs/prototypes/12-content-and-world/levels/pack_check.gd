extends Node
func _ready() -> void:
	var r: Registry = load("res://data/enemies.tres")
	print("@@ level 9: ", r.filter_by_value(&"level", 9), " fence ", load("res://levels/fence.res").get_class(), " placer in pack ", DirAccess.dir_exists_absolute("res://addons/asset_placer"), " perfetto dir ", DirAccess.dir_exists_absolute("res://addons/perfetto_trace"), " road ", ClassDB.class_exists(&"Node3D") and RoadBuilder != null)
	get_tree().quit()
