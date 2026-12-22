# What a control draws and with which font: read by textsize.gd and shot.gd, so both check the text the player sees. The
# theme's font is not always it: a Label's LabelSettings replaces the size, and the font when it has one; a RichTextLabel has a
# font and a size per style, and BBCode that sets its own; a SpinBox draws with the LineEdit inside it.
extends RefCounted

const RICH_STYLES := {"": ["normal_font", "normal_font_size"], "b": ["bold_font", "bold_font_size"], "i": ["italics_font", "italics_font_size"],
	"bi": ["bold_italics_font", "bold_italics_font_size"], "code": ["mono_font", "mono_font_size"]}


# The texts a control draws, each as { text, font, size }: one for most, one per style of a RichTextLabel, one per item of a
# list or tab bar. Translated as the control does it. Empty when it has no text.
static func runs(control: Control) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	if control is SpinBox:
		return runs((control as SpinBox).get_line_edit())
	if control is TabContainer:
		return runs((control as TabContainer).get_tab_bar()) if (control as TabContainer).tabs_visible else found
	if control is RichTextLabel:
		return _rich_runs(control)
	var texts := PackedStringArray()
	if control is LineEdit:
		var edit := control as LineEdit
		# What was typed is not translated, the placeholder is.
		if edit.text == "":
			texts.append(edit.atr(edit.placeholder_text))
		else:
			texts.append(edit.secret_character.left(1).repeat(edit.text.length()) if edit.secret else edit.text)
	elif control is TextEdit:
		var edit := control as TextEdit
		texts.append(edit.text if edit.text != "" else edit.atr(edit.placeholder_text))
	elif control is ItemList:
		for i in (control as ItemList).item_count:
			texts.append(control.atr((control as ItemList).get_item_text(i)))
	elif control is TabBar:
		for i in (control as TabBar).tab_count:
			if not (control as TabBar).is_tab_hidden(i):
				texts.append(control.atr((control as TabBar).get_tab_title(i)))
	elif control is Label:
		var shown := control.atr((control as Label).text)
		texts.append(shown.to_upper() if (control as Label).uppercase else shown)
	elif control is Button or control is LinkButton:
		texts.append(control.atr(str(control.get("text"))))
	var style := base(control)
	for text in texts:
		if text.strip_edges() != "":
			found.append({"text": text, "font": style["font"], "size": style["size"]})
	return found


# The font and size a control draws plain text with, as { font, size }.
static func base(control: Control) -> Dictionary:
	if control is SpinBox:
		return base((control as SpinBox).get_line_edit())
	if control is RichTextLabel:
		return _rich_style(control, "")
	var settings: LabelSettings = (control as Label).label_settings if control is Label else null
	if settings != null:
		return {"font": settings.font if settings.font != null else control.get_theme_font("font"), "size": settings.font_size}
	return {"font": control.get_theme_font("font"), "size": control.get_theme_font_size("font_size")}


static func _rich_style(label: RichTextLabel, style: String) -> Dictionary:
	return {"font": label.get_theme_font(RICH_STYLES[style][0]), "size": label.get_theme_font_size(RICH_STYLES[style][1])}


# A RichTextLabel's text by style. Text added in code (append_text, push_font, add_text) keeps no tags to read, so it counts
# as drawn with the normal font.
static func _rich_runs(label: RichTextLabel) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var source := label.atr(label.text)
	if not label.bbcode_enabled or label.text == "":
		var plain := source if label.text != "" else label.get_parsed_text()
		if plain.strip_edges() != "":
			found.append(_rich_style(label, "").merged({"text": plain}))
		return found
	var tag := RegEx.create_from_string("\\[(/?)([a-z_]+)([^\\[\\]]*)\\]")
	var open: Array[Dictionary] = []   # the open font tags: { name, font, size, forced }
	var from := 0
	while from <= source.length():
		var hit := tag.search(source, from)
		_add_rich(found, label, open, source.substr(from) if hit == null else source.substr(from, hit.get_start() - from))
		if hit == null:
			break
		from = hit.get_end()
		var name := hit.get_string(2)
		if hit.get_string(1) != "":
			if not open.is_empty() and open.back()["name"] == name:
				open.pop_back()
			continue
		var rest := hit.get_string(3).strip_edges()
		match name:
			"img":   # its content is a path
				var end := source.find("[/img]", from)
				from = end + 6 if end >= 0 else from
			"lb":
				_add_rich(found, label, open, "[")
			"rb":
				_add_rich(found, label, open, "]")
			"char":
				_add_rich(found, label, open, char(rest.trim_prefix("=").hex_to_int()))
			"b", "i", "code":
				var bold := name == "b" or open.any(func(t): return t["name"] == "b")
				var italic := name == "i" or open.any(func(t): return t["name"] == "i")
				var style := _rich_style(label, name if name == "code" else ("bi" if bold and italic else name))
				open.append({"name": name, "font": style["font"], "size": style["size"], "forced": 0})
			"font_size":
				open.append({"name": name, "font": null, "size": 0, "forced": rest.trim_prefix("=").to_int()})
			"font", "dropcap":
				open.append(_font_tag(name, rest))
	return found


# [font=res://a.ttf], [font name=res://a.ttf size=20] and [dropcap font=res://a.ttf font_size=50].
static func _font_tag(name: String, rest: String) -> Dictionary:
	var path := ""
	var size := 0
	if rest.begins_with("="):
		path = rest.substr(1)
	else:
		for part in rest.split(" ", false):
			match part.get_slice("=", 0):
				"name", "n", "font", "f":
					path = part.get_slice("=", 1)
				"size", "s", "font_size":
					size = part.get_slice("=", 1).to_int()
	path = path.strip_edges().trim_prefix("\"").trim_suffix("\"")
	return {"name": name, "font": load(path) as Font if path != "" and ResourceLoader.exists(path) else null, "size": size, "forced": 0}


# As Godot picks them: the innermost font; the innermost [font_size], else the innermost size that came with a font.
static func _add_rich(found: Array[Dictionary], label: RichTextLabel, open: Array[Dictionary], text: String) -> void:
	if text.strip_edges() == "":
		return
	var run := _rich_style(label, "")
	var forced := 0
	for t in open:
		if t["font"] != null:
			run["font"] = t["font"]
		if t["size"] > 0:
			run["size"] = t["size"]
		if t["forced"] > 0:
			forced = t["forced"]
	if forced > 0:
		run["size"] = forced
	run["text"] = text
	found.append(run)
