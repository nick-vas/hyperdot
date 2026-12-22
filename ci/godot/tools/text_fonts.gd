# What a control draws and with which font: read by textsize.gd and shot.gd, so both check the text the player sees. The
# theme's font is not always it: a Label's LabelSettings replaces the size, and the font when it has one; a RichTextLabel has a
# font and a size per style, and BBCode that sets its own; a SpinBox draws with the LineEdit inside it.
extends RefCounted

const RICH_STYLES := {"": ["normal_font", "normal_font_size"], "b": ["bold_font", "bold_font_size"], "i": ["italics_font", "italics_font_size"],
	"bi": ["bold_italics_font", "bold_italics_font_size"], "code": ["mono_font", "mono_font_size"]}
# BBCode tags that close; any other name in brackets is drawn as it is written.
const RICH_TAGS := ["b", "i", "u", "s", "code", "p", "center", "left", "right", "fill", "indent", "url", "hint", "font", "font_size", "dropcap",
	"opentype_features", "otf", "lang", "color", "outline_size", "outline_color", "table", "cell", "ul", "ol", "bgcolor", "fgcolor",
	"pulse", "wave", "tornado", "shake", "fade", "rainbow"]
# Tags that stand alone and draw no letters: line breaks, rules and direction marks.
const RICH_SINGLE_TAGS := ["br", "hr", "lrm", "rlm", "lre", "rle", "lro", "rlo", "pdf", "alm", "lri", "rli", "fsi", "pdi", "zwj", "zwnj", "wj", "shy"]


# The texts a control draws, each as { text, font, size }: one for most, one per style of a RichTextLabel, one per item of a
# list or tab bar. Translated as the control does it. Empty when it has no text. Rich text filled by code has "fonts" too:
# all the label has, as which of them draws which letter is not known.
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
			var item := (control as ItemList).get_item_text(i)
			texts.append(item if _untranslated(control, i) else control.atr(item))
	elif control is TabBar:
		for i in (control as TabBar).tab_count:
			if not (control as TabBar).is_tab_hidden(i):
				texts.append(control.atr((control as TabBar).get_tab_title(i)))
	elif control is Label:
		var shown := control.atr((control as Label).text)
		texts.append(shown.to_upper() if (control as Label).uppercase else shown)
	elif control is OptionButton and (control as OptionButton).selected >= 0 and _untranslated((control as OptionButton).get_popup(), (control as OptionButton).selected):
		texts.append((control as OptionButton).text)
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


# An item whose own auto-translation is off (Godot 4.5+ has the setting).
static func _untranslated(list: Object, item: int) -> bool:
	return list.has_method("get_item_auto_translate_mode") and int(list.call("get_item_auto_translate_mode", item)) == Node.AUTO_TRANSLATE_MODE_DISABLED


# Up to 4.7, bold, italic and code text have their own size; 4.8 draws them at the normal one.
static func _rich_style(label: RichTextLabel, style: String) -> Dictionary:
	var sized := "" if Engine.get_version_info()["hex"] >= 0x040800 else style
	return {"font": label.get_theme_font(RICH_STYLES[style][0]), "size": label.get_theme_font_size(RICH_STYLES[sized][1])}


# A RichTextLabel's text by style. Text added in code (append_text, push_font, add_text) keeps no tags to read: when what the
# label shows is not what its text property says, it is one run in the normal size.
static func _rich_runs(label: RichTextLabel) -> Array[Dictionary]:
	var source := label.atr(label.text)
	var found: Array[Dictionary] = []
	if label.bbcode_enabled:
		found = _read_bbcode(label, source)
	elif source.strip_edges() != "":
		found.append(_rich_style(label, "").merged({"text": source}))
	var shown := label.get_parsed_text()
	if _letters("".join(found.map(func(run): return run["text"]))) == _letters(shown):
		return found
	found.clear()
	if shown.strip_edges() != "":
		found.append(_rich_style(label, "").merged({"text": shown, "fonts": RICH_STYLES.values().map(func(names): return label.get_theme_font(names[0]))}))
	return found


# The text without white space and invisible marks: tables, lists and [br] add some.
static func _letters(text: String) -> String:
	return RegEx.create_from_string("[\\s\\p{Cf}\\x{FFFC}]+").sub(text, "", true)


static func _read_bbcode(label: RichTextLabel, source: String) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var known := RICH_TAGS.duplicate()
	for effect in label.custom_effects:
		if effect != null and effect.get("bbcode") != null:
			known.append(str(effect.get("bbcode")))
	var tag := RegEx.create_from_string("\\[(/?)([A-Za-z_][A-Za-z0-9_]*)((?:[^\\[\\]\"']|\"[^\"]*\"|'[^']*')*)\\]")
	var open: Array[Dictionary] = []   # { name, and for a font tag: font, size, forced }
	var from := 0
	while true:
		var hit := tag.search(source, from)
		_add_rich(found, label, open, source.substr(from) if hit == null else source.substr(from, hit.get_start() - from))
		if hit == null:
			return found
		from = hit.get_end()
		var name := hit.get_string(2)
		var rest := hit.get_string(3)
		if hit.get_string(1) != "":
			# Only the innermost tag closes; any other closing tag is text.
			if rest == "" and not open.is_empty() and open.back()["name"] == name:
				open.pop_back()
			else:
				_add_rich(found, label, open, hit.get_string())
		elif name == "img":   # its content is a path
			var end := source.find("[/img]", from)
			from = end + 6 if end >= 0 else from
		elif name == "lb" or name == "rb":
			_add_rich(found, label, open, "[" if name == "lb" else "]")
		elif name == "char":
			var hex := rest.strip_edges().trim_prefix("=")
			var code := hex.hex_to_int() if hex.is_valid_hex_number() else 0
			# A code that is no character shows as U+FFFD.
			_add_rich(found, label, open, char(code if code > 0 and code <= 0x10FFFF and (code < 0xD800 or code > 0xDFFF) else 0xFFFD))
		elif (name == "b" or name == "i" or name == "code") and rest == "":
			var bold := name == "b" or open.any(func(t): return t["name"] == "b")
			var italic := name == "i" or open.any(func(t): return t["name"] == "i")
			open.append(_rich_style(label, name if name == "code" else ("bi" if bold and italic else name)).merged({"name": name}))
		elif name == "font_size":
			open.append({"name": name, "forced": rest.strip_edges().trim_prefix("=").to_int()})
		elif name == "font" or name == "dropcap":
			open.append(_font_tag(label, name, rest))
		elif known.has(name) and not (name == "b" or name == "i" or name == "code"):
			open.append({"name": name})
		elif not RICH_SINGLE_TAGS.has(name):
			_add_rich(found, label, open, hit.get_string())
	return found


# [font=res://a.ttf], [font name="res://a.ttf" size=20] and [dropcap font=res://a.ttf font_size=50]. Without a size it is the
# normal one, whatever is around the tag.
static func _font_tag(label: RichTextLabel, name: String, rest: String) -> Dictionary:
	var style := _rich_style(label, "")
	for hit in RegEx.create_from_string("([a-z_]*)=(\"[^\"]*\"|'[^']*'|\\S+)").search_all(rest):
		var value := hit.get_string(2)
		if value.length() > 1 and (value[0] == "\"" or value[0] == "'"):
			value = value.substr(1, value.length() - 2)
		match hit.get_string(1):
			"", "name", "n", "font", "f":
				if ResourceLoader.exists(value):
					var font := load(value) as Font
					style["font"] = font if font != null else style["font"]
			"size", "s", "font_size":
				style["size"] = value.to_int() if value.to_int() > 0 else style["size"]
	return style.merged({"name": name})


# As Godot picks them: the innermost font tag's font and size, and the innermost [font_size] over any of them.
static func _add_rich(found: Array[Dictionary], label: RichTextLabel, open: Array[Dictionary], text: String) -> void:
	if text.strip_edges() == "":
		return
	var run := _rich_style(label, "")
	var forced := 0
	for t in open:
		if t.has("font"):
			run["font"] = t["font"]
			run["size"] = t["size"]
		elif t.get("forced", 0) > 0:
			forced = t["forced"]
	if forced > 0:
		run["size"] = forced
	run["text"] = text
	found.append(run)
