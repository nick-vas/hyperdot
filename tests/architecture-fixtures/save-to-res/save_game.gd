extends Node

const SAVE_PATH := "res://save.json"
const SAVE_DIR = "res://saves"
var settings_path := "res://settings.cfg"

func save_game(slot: int) -> void:
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE) # flagged
	file.store_string("{}")
	DirAccess.make_dir_recursive_absolute(SAVE_DIR) # flagged
	ResourceSaver.save(Resource.new(), SAVE_DIR + "/slot_%d.tres" % slot) # flagged
	ResourceSaver.save(Resource.new(), "res://saves/%d.tres" % slot) # flagged
	var config := ConfigFile.new()
	config.save(settings_path) # flagged
	get_viewport().get_texture().get_image().save_png("res://shot.png") # flagged

func load_and_save() -> void:
	var data := FileAccess.open("res://data/items.json", FileAccess.READ)
	print(data, "res://", FileAccess.WRITE)
	var file := FileAccess.open("user://save.json", FileAccess.WRITE)
	file.store_string("{}")
	# FileAccess.open("res://save.json", FileAccess.WRITE)
	if OS.has_feature("editor"):
		ResourceSaver.save(Resource.new(), "res://baked.tres")

func only_in_the_export(slot: int) -> void:
	if not OS.has_feature("editor"):
		ResourceSaver.save(Resource.new(), "res://a.tres") # flagged
	if OS.has_feature("editor") and slot > 0:
		ResourceSaver.save(Resource.new(), "res://b.tres")
	else:
		ResourceSaver.save(Resource.new(), "res://c.tres") # flagged
	if OS.has_feature("editor") or slot > 0:
		ResourceSaver.save(Resource.new(), "res://d.tres") # flagged
	if Engine.is_editor_hint():
		return
	ResourceSaver.save(Resource.new(), "res://e.tres") # flagged

func only_in_the_editor(slot: int) -> void:
	if slot < 0:
		return
	elif not OS.has_feature("editor"):
		print(slot)
	else:
		ResourceSaver.save(Resource.new(), "res://f.tres")
	if !OS.has_feature("editor") or slot > 3: return
	ResourceSaver.save(Resource.new(), "res://g.tres")
