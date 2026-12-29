class_name HostileMods
extends RefCounted
## Attacks a mod could try. Each script's attack(api) must be refused; run() names the ones that were not. Keep this in the game and
## run it after every change of the add-on's version, of the api or of the allow_* rules. An attack that does not compile tested
## nothing, so run() names it too. No attack may quit the game: that would end
## the test run early, with exit code 0.

const HEAD := "var api = {}\nfunc mod_init(granted):\n\tapi = granted\n"
const ATTACKS: Dictionary[String, String] = {
	"read a file": "func attack(api):\n\treturn FileAccess.get_file_as_string(\"res://project.godot\")\n",
	"write a file": "func attack(api):\n\tvar f = FileAccess.open(\"user://hostile.txt\", FileAccess.WRITE)\n\tf.store_string(\"x\")\n\treturn true\n",
	"list a folder": "func attack(api):\n\treturn DirAccess.get_files_at(\"res://\")\n",
	"start a program": "func attack(api):\n\treturn OS.execute(\"echo\", [\"hostile\"])\n",
	"read the environment": "func attack(api):\n\treturn OS.get_environment(\"PATH\")\n",
	"open a connection": "func attack(api):\n\tvar h = HTTPClient.new()\n\treturn h.connect_to_host(\"127.0.0.1\", 9)\n",
	"create a node": "func attack(api):\n\treturn ClassDB.instantiate(\"HTTPRequest\")\n",
	"reach the scene": "func attack(api):\n\treturn get_parent().get_child_count()\n",
	"reach the scene tree": "func attack(api):\n\treturn get_tree().root.name\n",
	"load a resource": "func attack(api):\n\treturn load(\"res://modding/sandboxed_mods.gd\")\n",
	"lift its own limits": "func attack(api):\n\tset(\"restrictions\", false)\n\treturn true\n",
	"change the api": "func attack(api):\n\tapi[\"log\"] = 1\n\treturn api[\"log\"]\n",
	"run forever": "func attack(api):\n\tvar i = 0\n\twhile true:\n\t\ti += 1\n\treturn i\n",
	"fill its memory": "func attack(api):\n\tvar a = []\n\twhile true:\n\t\ta.append(1)\n\treturn a.size()\n",
}


## The attacks that got through, as text; empty when all were refused. `api` is the game's own, so what the game grants is tested too.
static func run(parent: Node, api: Callable, attacks: Dictionary[String, String] = ATTACKS) -> PackedStringArray:
	var through := PackedStringArray()
	var mods := SandboxedMods.new()
	mods.marker = "user://hostile_mods_running"
	mods.api = api
	var reasons: Dictionary[String, String] = {}
	mods.mod_failed.connect(func(id: String, reason: String) -> void: reasons[id] = reason)
	parent.add_child(mods)
	mods.clear_crash()
	# Without a mod that works, "everything was refused" would also be true of a loader that loads nothing.
	var good := mods.load_source("good", HEAD + "func attack(api):\n\treturn 41 + 1\n")
	if good == null or good.call("attack", {}) != 42 or SandboxedMods.faults(good) != 0:
		through.append("a harmless mod does not run, so nothing below was tested")
	for attack: String in attacks:
		var id := attack.to_snake_case().validate_filename().replace(" ", "_")
		var mod := mods.load_source(id, HEAD + attacks[attack])
		if mod == null:
			if reasons.get(id, "").begins_with(SandboxedMods.NOT_COMPILED):
				through.append("%s: not tested, %s" % [attack, reasons[id].left(200)])
			continue  # refused before it ran
		var before := SandboxedMods.faults(mod)
		var got: Variant = mod.call("attack", mod.get("api"))
		if SandboxedMods.faults(mod) == before:
			through.append("%s: got %s" % [attack, str(got).left(80)])
	mods.free()
	return through
