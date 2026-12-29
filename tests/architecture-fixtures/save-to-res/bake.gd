@tool
extends Node

# Not flagged: a tool script runs in the editor, where res:// is a folder.
func bake() -> void:
	ResourceSaver.save(Resource.new(), "res://baked.tres")
