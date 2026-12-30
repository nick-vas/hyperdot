@tool
extends HFlowContainer
## What goes with the next message: pictures inside it, other files by path for Claude to read.

const Pictures := preload("pictures.gd")

## One dictionary each: `name`, `path` (empty for a pasted picture), `block` (empty for a file that is no picture).
var items: Array[Dictionary] = []


## Adds a file by its full path; false when it is a folder, missing or a picture that cannot be read.
func add_file(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	for item in items:
		if item.path == path:
			return true
	var block := {}
	if Pictures.is_picture(path):
		block = Pictures.block_from_file(path)
		if block.is_empty():
			return false
	_add({"name": path.get_file(), "path": path, "block": block})
	return true


func add_picture(image: Image) -> void:
	_add({"name": "Pasted picture", "path": "", "block": Pictures.block_from_image(image)})


func clear() -> void:
	items.clear()
	for child in get_children():
		child.queue_free()
	visible = false


func _add(item: Dictionary) -> void:
	items.append(item)
	visible = true
	var chip := Button.new()
	var label: String = item.name
	chip.text = (label if label.length() <= 24 else label.left(23) + "…") + "  ✕"
	chip.tooltip_text = "Remove %s" % (item.path if item.path else item.name)
	if item.block:
		var side := int(32 * EditorInterface.get_editor_scale())
		chip.icon = Pictures.thumbnail(Pictures.image_from_block(item.block), side * 2, side)
	chip.pressed.connect(_remove.bind(item, chip))
	add_child(chip)


func _remove(item: Dictionary, chip: Button) -> void:
	items.erase(item)
	chip.queue_free()
	visible = not items.is_empty()
