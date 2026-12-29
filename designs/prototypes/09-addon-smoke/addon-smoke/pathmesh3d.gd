extends Node
func _ready() -> void:
	if ClassDB.class_exists("PathMesh3D") and ClassDB.can_instantiate("PathMesh3D"): print("[smoke] ok PathMesh3D is registered")
	else: print("[smoke] fail PathMesh3D is not registered")
	print("[smoke] done")
	get_tree().quit()
