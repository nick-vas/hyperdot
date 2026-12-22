extends SceneTree
# Compares what tools/text_fonts.gd (-- --tool=<path>) says a RichTextLabel draws with what Godot lays out: the width of each
# BBCode below. Prints "@@probe bad ..." for a difference and "@@probe done <count>".

const CASES := [
	"AAAA", "[b]AAAA[/b]", "[i]AAAA[/i]", "[b][i]AAAA[/i][/b]", "[code]AAAA[/code]", "[font_size=20][b]AAAA[/b][/font_size]",
	"[b][font_size=20]AAAA[/font_size][/b]", "[font size=30]AAAA[/font]", "[b][font size=30]AAAA[/font][/b]",
	"[font size=30][b]AAAA[/b][/font]", "[b][font=res://digits.tres]AAAA[/font][/b]",
	"[font=res://digits.tres][b]AAAA[/b][/font]", "[font=res://digits.tres size=30]AAAA[/font]",
	"[font name=\"res://latin letters.tres\" size=30]AAAA[/font]", "[font='res://digits.tres']AAAA[/font]",
	"[font=\"res://digits.tres\"]AAAA[/font]", "[b][color=red]AAAA[/b]A", "x[/b]y", "[e] go", "Press [E]", "[char=0]A",
	"[char=zz]A", "[char=110000]A", "[hint=\"a]b\"]A[/hint]", "[img=1x1]res://dot.svg[/img]A", "[color=red]AA[/color]B",
	"[b]AA[/i]AA", "[lb]b[rb]", "[b ]AA", "[u][b]AAAA", "[br]A", "[font n=res://digits.tres s=22]AA[/font]",
	"[font_size=0]AA[/font_size]", "[url=x]A[/url]", "[wave amp=5]AB[/wave]", "[lang=ja]A[/lang]", "[otf=wght=400]A[/otf]",
	"[dropcap font_size=50]A[/dropcap]BB", "[center]A[/center]", "a [1] b"]


func _initialize() -> void:
	var fonts: GDScript = load(OS.get_cmdline_user_args()[0].trim_prefix("--tool="))
	await process_frame
	for sizes in [[16, 60], [40, 16]]:   # the normal size, and that of the other styles
		for bbcode in CASES:
			var label := RichTextLabel.new()
			label.bbcode_enabled = true
			label.size = Vector2(900, 200)
			label.autowrap_mode = TextServer.AUTOWRAP_OFF
			for style in ["normal", "bold", "italics", "bold_italics", "mono"]:
				label.add_theme_font_size_override(style + "_font_size", sizes[0] if style == "normal" else sizes[1])
			root.add_child(label)
			label.text = bbcode
			var width := 0.0
			var guessed := false
			for run in fonts.runs(label):
				width += (run["font"] as Font).get_string_size(run["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, run["size"]).x
				guessed = guessed or run.has("fonts")
			if guessed or absf(width - label.get_content_width()) > 3.0:
				print("@@probe bad %s %s: Godot shows '%s', %d px wide; the kit says %.1f px%s" % [sizes, bbcode, label.get_parsed_text(), label.get_content_width(), width, " and other text" if guessed else ""])
	print("@@probe done %d" % CASES.size())
	quit()
