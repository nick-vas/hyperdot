extends SceneTree
# Two pictures of sway_pair.tscn, row by row: the share of each band of rows whose pixels changed. Prints one COMPARE
# line of JSON: the bottom tenth of the blades (the roots) and the top tenth.


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var a := Image.load_from_file(args[0])
	var b := Image.load_from_file(args[1])
	# The blades' rows: from the first row with a drawn pixel to the last.
	var first := -1
	var last := -1
	for y in a.get_height():
		for x in a.get_width():
			if a.get_pixel(x, y).g > 0.1 or b.get_pixel(x, y).g > 0.1:
				if first < 0:
					first = y
				last = y
				break
	var band := maxi((last - first + 1) / 10, 1)
	var changed := func(from: int, to: int) -> float:
		var n := 0
		var moved := 0
		for y in range(from, to):
			for x in a.get_width():
				var pa := a.get_pixel(x, y).g > 0.1
				var pb := b.get_pixel(x, y).g > 0.1
				if pa or pb:
					n += 1
					if pa != pb:
						moved += 1
		return float(moved) / maxi(n, 1)
	print("COMPARE ", JSON.stringify({"rows": last - first + 1, "top": snappedf(changed.call(first, first + band), 0.001), "roots": snappedf(changed.call(last - band + 1, last + 1), 0.001)}))
	quit()
