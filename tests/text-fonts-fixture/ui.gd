extends Control
# Text set by code: the labels keep no tags that say which font draws it.


func _ready() -> void:
	$CodeStyled.append_text("12 [b]Go[/b]")
	$CodeIcon.append_text("7 " + char(0xE001))
	$CodeMissing.append_text("Old 始")
	$CodeReplaced.clear()
	$CodeReplaced.append_text("fine")
	$Items.add_item("TITLE")
	$Items.set_item_auto_translate_mode(0, Node.AUTO_TRANSLATE_MODE_DISABLED)
