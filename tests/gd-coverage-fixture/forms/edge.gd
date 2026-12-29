class_name Edge extends RefCounted
static var total := 0
var hp: int = 3:
	set(value):
		hp = maxi(value, 0)
	get:
		return hp
var one := 1
static func sq(x: int) -> int: return x * x
func pick(v: Variant) -> String:
	match v:
		1, 2:
			return "low"
		{"a": var q} when q > 3:
			return "dict"
		_:
			pass
	var f := func(a: int) -> int:
		return a + 1
	var g := func(a: int) -> int: return a + 2
	if v is String: return "s"
	elif v == 9:
		return str(f.call(1),
			g.call(2))
	else:
		return "text
	can't end # here"
func threads() -> int:
	var ts: Array[Thread] = []
	for i in 4:
		var t := Thread.new()
		t.start(work)
		ts.append(t)
	for t in ts: t.wait_to_finish()
	return total
func work() -> void:
	for i in 2000:
		if i % 2 == 0:
			sq(i)
		else:
			continue
	@warning_ignore("integer_division")
	var z := 3 / 2
	z += \
		1
class In:
	var p := 1
	func up() -> int:
		p += 1
		return p
func never() -> void:
	pass
