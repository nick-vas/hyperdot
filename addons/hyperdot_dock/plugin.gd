@tool
extends EditorPlugin

const ChatDock := preload("chat_dock.gd")
const Scenes := preload("scenes.gd")

var _dock: ChatDock
## Godot 4.6+ wraps docks in an EditorDock; older versions take the control directly.
var _editor_dock: Node


func _enter_tree() -> void:
	# An editor without a window, as in an import or export from the command line, has no use for a chat.
	if DisplayServer.get_name() == "headless":
		return
	_dock = ChatDock.new()
	_dock.name = "Hyperdot"
	if ClassDB.class_exists("EditorDock"):
		_editor_dock = ClassDB.instantiate("EditorDock")
		_editor_dock.set("title", "Hyperdot")
		_editor_dock.set("layout_key", "hyperdot_dock")
		_editor_dock.set("default_slot", DOCK_SLOT_RIGHT_UL)
		_editor_dock.add_child(_dock)
		call("add_dock", _editor_dock)
	else:
		add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)
	main_screen_changed.connect(_dock.set_main_screen)
	scene_saved.connect(Scenes.remember)
	resource_saved.connect(Scenes.remember_text)
	scene_changed.connect(func(_root: Node) -> void: Scenes.follow())
	EditorInterface.get_script_editor().editor_script_changed.connect(Scenes.remember_script)


func _exit_tree() -> void:
	if not is_instance_valid(_dock):
		return
	EditorInterface.get_script_editor().editor_script_changed.disconnect(Scenes.remember_script)
	_dock.shutdown()
	if _editor_dock:
		call("remove_dock", _editor_dock)
		_editor_dock.queue_free()
		_editor_dock = null
	else:
		remove_control_from_docks(_dock)
		_dock.queue_free()
	_dock = null
