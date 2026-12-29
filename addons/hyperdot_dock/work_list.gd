@tool
extends VBoxContainer
## Claude's own task list, and the subagents and commands it has running in the background.

signal stop_clicked(task_id: String)

const MARKS := {"completed": "☑", "in_progress": "▸"}

## `{text, status}` by the task's id.
var _tasks := {}
var _background: Array = []
## What each background task last did, by its id.
var _progress := {}


func reset() -> void:
	_tasks.clear()
	_background.clear()
	_progress.clear()
	_update()


## Follows the tools with which Claude keeps its list; which one it has depends on the model.
func follow_tool(tool: String, input: Dictionary) -> void:
	match tool:
		"TodoWrite":
			_tasks.clear()
			for todo: Dictionary in input.get("todos", []):
				_tasks[str(_tasks.size() + 1)] = {"text": str(todo.get("content", "")), "status": todo.get("status", "")}
		"TaskCreate":
			_tasks[str(_tasks.size() + 1)] = {"text": str(input.get("subject", "")), "status": "pending"}
		"TaskUpdate":
			var id := str(input.get("taskId", ""))
			if input.get("status") == "deleted":
				_tasks.erase(id)
			elif _tasks.has(id):
				_tasks[id].text = str(input.get("subject", _tasks[id].text))
				_tasks[id].status = input.get("status", _tasks[id].status)
		_:
			return
	_update()


func set_background(tasks: Array) -> void:
	_background = tasks.filter(func(one: Dictionary) -> bool: return not one.get("ambient", false))
	_update()


func set_progress(task_id: String, text: String) -> void:
	_progress[task_id] = text
	_update()


## A finished list has done its work.
func clear_finished() -> void:
	if _tasks.values().all(func(one: Dictionary) -> bool: return one.status == "completed"):
		_tasks.clear()
		_update()


func _update() -> void:
	for child in get_children():
		child.queue_free()
	for task: Dictionary in _tasks.values():
		_add_label(self, "%s %s" % [MARKS.get(task.status, "☐"), task.text], task.status == "completed")
	for task: Dictionary in _background:
		var id := str(task.get("task_id", ""))
		var row := HBoxContainer.new()
		add_child(row)
		_add_label(row, "⟳ %s%s" % [task.get("description", ""), " · " + _progress[id] if _progress.has(id) else ""], false)
		var stop := Button.new()
		stop.text = "Stop"
		stop.pressed.connect(func() -> void: stop_clicked.emit(id))
		row.add_child(stop)
	visible = not (_tasks.is_empty() and _background.is_empty())


func _add_label(to: Container, text: String, is_dim: bool) -> void:
	var label := Label.new()
	label.text = text
	label.tooltip_text = text
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if is_dim:
		label.add_theme_color_override("font_color", get_theme_color("font_disabled_color", "Editor"))
	to.add_child(label)
