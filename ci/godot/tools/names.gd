extends SceneTree
# The names a generated class must not take, for Update-GodotNames.ps1: every engine class (ClassDB), singleton and
# built-in type, one per line after NAMES-START.


func _init() -> void:
	var names := {}
	for name in ClassDB.get_class_list():
		names[String(name)] = true
	for name in Engine.get_singleton_list():
		names[String(name)] = true
	for type in TYPE_MAX:
		var text := type_string(type)
		if text != "" and text != "Nil" and text != "<null>":
			names[text] = true
	var sorted := names.keys()
	sorted.sort()
	print("NAMES-START")
	for name in sorted:
		print(name)
	print("NAMES-END")
	quit()
