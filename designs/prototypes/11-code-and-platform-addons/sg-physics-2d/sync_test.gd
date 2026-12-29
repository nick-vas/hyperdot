# GGPO's SyncTest in GDScript that names the field. The sim has save() -> Dictionary, load_state(d), step(input).
class_name SyncTest
extends RefCounted

static func run(sim: Object, inputs: Array, depth := 7) -> String:
	var saved := []; var after := []
	saved.resize(depth); after.resize(depth)
	for t in inputs.size():
		saved[t % depth] = sim.save().duplicate(true)
		sim.step(inputs[t])
		after[t % depth] = sim.save().duplicate(true)
		var from := maxi(0, t + 1 - depth)
		sim.load_state(saved[from % depth].duplicate(true))
		for k in range(from, t + 1):
			sim.step(inputs[k])
			var why := diff(after[k % depth], sim.save(), "")
			if why != "": return "tick %d: %s" % [k + 1, why]
	return ""

static func diff(a: Variant, b: Variant, path: String) -> String:
	if typeof(a) != typeof(b): return "%s: type changed" % path
	if a is Dictionary:
		var keys: Array = a.keys(); keys.sort()
		if a.size() != b.size(): return "%s: %d keys, then %d" % [path, a.size(), b.size()]
		for k in keys:
			if not b.has(k): return "%s.%s: gone" % [path, k]
			var d := diff(a[k], b[k], "%s.%s" % [path, k])
			if d != "": return d
		return ""
	if a is Array:
		if a.size() != b.size(): return "%s: %d items, then %d" % [path, a.size(), b.size()]
		for i in a.size():
			var d := diff(a[i], b[i], "%s[%d]" % [path, i])
			if d != "": return d
		return ""
	return "" if var_to_bytes(a) == var_to_bytes(b) else "%s: %s, then %s" % [path, a, b]
