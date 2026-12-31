# Loads every script, scene, resource and shader in the project, and instantiates every scene, so that broken
# references and parse errors fail CI even in files no test touches. Run by the "validate" runner:
#   godot --headless --path <project> -s <this file>
# Each file is wrapped in marker lines; the runner attributes any ERROR printed in between to that file.
extends SceneTree

const StandIn = preload("stand_in.gd")
const EXTENSIONS := ["gd", "tscn", "scn", "tres", "res", "gdshader"]
# The kit's default results folders (as Find-ProjectFiles prunes them): a run or a tool may leave files there without a
# .gdignore, such as Godot's own editor settings when its config folder was pointed inside the project.
const SKIP_DIRS := ["res://addons", "res://.godot", "res://test-results", "res://TestResults"]


func _initialize() -> void:
	# Godot 4.5+: collect each file's errors in-process, so they are reported with its end marker on stdout.
	var capture: Object = null
	if ClassDB.class_exists("Logger"):
		capture = load(get_script().resource_path.get_base_dir().path_join("validate_logger.gd")).new()
		OS.call("add_logger", capture)
		# Not on Godot 4.4: it crashes when an autoload changes the scene away from the stand-in.
		StandIn.add(self)
	var files: Array[String] = []
	_collect("res://", files)
	files.sort()
	for path in files:
		if capture:
			capture.take()  # drop anything logged before this file
		_mark(capture, "@@validate begin %s" % path)
		var problem := _check(path, capture)
		if capture:
			for line in capture.take():
				print("@@validate error %s" % line)  # filtered by the runner like any engine error
		_mark(capture, "@@validate end %s %s" % [path, problem if problem else "ok"])
	_mark(capture, "@@validate done %d" % files.size())
	if capture:
		OS.call("remove_logger", capture)
	quit(0)


func _collect(dir: String, files: Array[String]) -> void:
	if dir in SKIP_DIRS or FileAccess.file_exists(dir.path_join(".gdignore")):
		return
	for sub in DirAccess.get_directories_at(dir):
		if not sub.begins_with("."):
			_collect(dir.path_join(sub), files)
	for file in DirAccess.get_files_at(dir):
		if file.get_extension() in EXTENSIONS:
			files.append(dir.path_join(file))


# Without a logger (before Godot 4.5) errors reach the log only on stderr, which has no order with stdout: mark files there.
func _mark(capture: Object, text: String) -> void:
	if capture:
		print(text)
	else:
		printerr(text)


func _check(path: String, capture: Object) -> String:
	var resource := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if resource == null:
		return "failed to load"
	if resource is Script:
		var script := resource as Script
		var abstract: bool = script.has_method("is_abstract") and script.call("is_abstract")
		if not script.can_instantiate() and not abstract:
			return "script does not compile"
	elif resource is PackedScene:
		# Instantiate without adding to the tree: constructors run, _ready does not.
		var node := (resource as PackedScene).instantiate()
		if node == null:
			return "scene does not instantiate"
		var problems := PackedStringArray()
		if capture:
			problems = _misplaced_nodes(path, resource as PackedScene, node, capture.vanished())
		problems.append_array(_clashing_nodes(path, resource as PackedScene))
		problems.append_array(_dropped_connections(path, resource as PackedScene, node))
		# This asks scripts for their properties and tries keys on them; what they print meanwhile is not the scene's error.
		var print_errors := Engine.print_error_messages
		Engine.print_error_messages = false
		var lost := _lost_in_nodes(resource as PackedScene, node)
		if path.get_extension() == "tscn":
			lost.append_array(_lost_in_sub_resources(path, _text_sections(path)))
		Engine.print_error_messages = print_errors
		node.free()
		if not lost.is_empty():
			problems.append(_lost_message(lost))
		return "; ".join(problems)
	elif path.get_extension() == "tres":
		var sections := _text_sections(path)
		var lost := PackedStringArray()
		var unknown := _unknown_keys(sections, resource)
		if not unknown.is_empty():
			lost.append("keeps %s, which %s no longer has" % [", ".join(unknown), _class_of(resource)])
		var print_errors := Engine.print_error_messages
		Engine.print_error_messages = false
		lost.append_array(_lost_in_sub_resources(path, sections))
		Engine.print_error_messages = print_errors
		return _lost_message(lost)
	elif resource is Shader:
		# Loading does not compile a shader headless; asking for its uniforms does, and prints SHADER ERROR if it is broken.
		# A fresh Shader with the same code compiles here, between this file's markers, even if Godot already compiled (and
		# reported) the loaded one at startup.
		var fresh := Shader.new()
		fresh.resource_path = path + ".validate"  # an #include "x.gdshaderinc" is looked for beside this path, when the code is set
		fresh.code = (resource as Shader).code + "\n// validate\n"  # different text, so no compile cache can skip it
		fresh.get_shader_uniform_list()
	return ""


# A key the class no longer has (a renamed or removed export) is dropped on load without an error, and the value is lost
# the next time the file is saved.
func _lost_message(lost: PackedStringArray) -> String:
	if lost.is_empty():
		return ""
	return "; ".join(lost) + " (a renamed or removed export?): the value is dropped on load and lost on the next save"


# The keys under [resource] in a text resource that are not stored properties of the loaded object.
func _unknown_keys(sections: Array[Dictionary], resource: Resource) -> PackedStringArray:
	var unknown := PackedStringArray()
	if _has_set(resource):
		return unknown
	var stored := {}
	for property in resource.get_property_list():
		if property["usage"] & PROPERTY_USAGE_STORAGE:
			stored[property["name"]] = true
	for section in sections:
		if section["tag"] != "resource":
			continue
		for key: String in section["keys"]:
			if not key.begins_with("metadata/") and not stored.has(key):
				unknown.append(key)
	return unknown


# The nodes this scene saves under a parent that is not there (a merge or a hand edit removed it or put it after the node, or an
# instanced or inherited scene lost it), and its changes to a node an instanced or inherited scene no longer has. Godot only
# warns: it moves such a node to the scene's root and drops such a change. The warnings also come from scenes this one
# instances, so each is matched with what this scene itself saves: the first kind names its scene, and for the second the node
# must be gone from this one. A node Godot found again by its unique id gives no warning.
func _misplaced_nodes(path: String, scene: PackedScene, top: Node, warnings: PackedStringArray) -> PackedStringArray:
	var misplaced := PackedStringArray()
	if warnings.is_empty():
		return misplaced
	var state := scene.get_state()
	for i in range(1, state.get_node_count()):
		var name := state.get_node_name(i)
		var parent := str(state.get_node_path(i, true))
		var moved := "Parent path '%s' for node '%s' has vanished" % [parent, name]
		var dropped := "Node '%s/%s' was modified from inside an instance" % [parent if parent == "." else parent.trim_prefix("./"), name]
		var at := parent.trim_prefix("./")
		for warning in warnings:
			if warning.begins_with(moved) and (warning.contains("instantiating: '%s'" % path) or not warning.contains("instantiating: '")):
				misplaced.append("node %s is saved under %s, which is not in the scene or stands later in the file%s: Godot puts it under the root" % [name, at, _node_line(path, name, at)])
				break
			if warning.begins_with(dropped) and not top.has_node(at.path_join(name)):
				misplaced.append("the scene changes %s, which its instanced or inherited scene no longer has%s: the change is dropped" % [str(name) if at == "." else at.path_join(name), _node_line(path, name, at)])
				break
	return misplaced


# Two nodes saved with one path, as when two branches each add a child of that name, in this scene or one here and one in the scene
# it inherits or instances. Godot loads both, every path finds the first, and the next save in the editor renames one. A change to
# an instance's node is saved without a type, so it is not a second node.
func _clashing_nodes(path: String, scene: PackedScene) -> PackedStringArray:
	var clashing := PackedStringArray()
	var state := scene.get_state()
	var seen := _instanced_paths(state)
	for i in state.get_node_count():
		var at := str(state.get_node_path(i)).trim_prefix("./")
		if i > 0 and state.get_node_type(i) == &"" and state.get_node_instance(i) == null and state.get_node_instance_placeholder(i) == "":
			continue
		if seen.has(at):
			var parent := str(state.get_node_path(i, true)).trim_prefix("./")
			clashing.append("the scene saves two nodes at %s%s" % [at, _node_line(path, state.get_node_name(i), parent)])
		seen[at] = true
	return clashing


# Whether the scene's entry makes a node. A change to a node of an instance is saved without a type.
func _makes_node(state: SceneState, i: int) -> bool:
	return i == 0 or state.get_node_type(i) != &"" or state.get_node_instance(i) != null or state.get_node_instance_placeholder(i) != ""


# The paths of the nodes a scene gets from the scene it inherits and the ones it instances, without the instances' own roots.
func _instanced_paths(state: SceneState) -> Dictionary:
	var paths := {}
	for i in state.get_node_count():
		var instanced := state.get_node_instance(i)
		if instanced == null:
			continue
		var below := instanced.get_state()
		var inside := _instanced_paths(below)
		for k in range(1, below.get_node_count()):
			if not _makes_node(below, k):
				continue
			inside[str(below.get_node_path(k)).trim_prefix("./")] = true
		for inner: String in inside:
			paths[inner if i == 0 else str(state.get_node_path(i)).trim_prefix("./").path_join(inner)] = true
	return paths


# The signal connections this scene saves from or to a node that is not there. Godot drops them without a word. A node that is
# saved but was freed by the scene's own code while it was made is no mistake of the file.
func _dropped_connections(path: String, scene: PackedScene, top: Node) -> PackedStringArray:
	var dropped := PackedStringArray()
	var state := scene.get_state()
	var saved := _instanced_paths(state)
	for i in state.get_node_count():
		# A change to an instance's node is saved without a type. It makes no node, and Godot may have found its node elsewhere.
		if _makes_node(state, i):
			saved[str(state.get_node_path(i)).trim_prefix("./")] = true
	for i in state.get_connection_count():
		var from := state.get_connection_source(i)
		var to := state.get_connection_target(i)
		var gone := from if not top.has_node(from) else to
		var what := [state.get_connection_signal(i), state.get_connection_method(i)]
		if top.has_node(gone) or saved.has(str(gone).trim_prefix("./")):
			continue
		var header := ["[connection signal=\"%s\"" % what[0], " from=\"%s\" to=\"%s\" method=\"%s\"" % [str(from).trim_prefix("./"), str(to).trim_prefix("./"), what[1]]]
		# Godot can find a moved node again by the unique ids the connection saves (a binary scene does not show whether it has them).
		# Between the method and the ids Godot writes the flags of a deferred or one-shot connection.
		var by_id := path.get_extension() != "tscn" or _header_line(path, header[0], header[1], "_uid_path=") != ""
		if by_id and _connects(top, what[0], what[1]):
			continue
		var line := _header_line(path, header[0], header[1])
		dropped.append("the connection of %s to %s() names %s, which is not in the scene%s: it is dropped" % [what[0], what[1], str(gone).trim_prefix("./"), line])
	return dropped


func _connects(node: Node, signal_name: StringName, method: StringName) -> bool:
	if node.has_signal(signal_name):
		for connection in node.get_signal_connection_list(signal_name):
			if connection["callable"].get_method() == method and connection["flags"] & CONNECT_PERSIST:
				return true
	return node.get_children().any(func(child: Node) -> bool: return _connects(child, signal_name, method))


# " (res://x.tscn:12)", the line of a node's header in a text scene (the last, when two have one path), or nothing for a binary one.
func _node_line(path: String, name: String, parent: String) -> String:
	return _header_line(path, "[node name=\"%s\"" % name, " parent=\"%s\"" % parent)


func _header_line(path: String, start: String, part: String, also := "") -> String:
	if path.get_extension() == "tscn":
		var lines := FileAccess.get_file_as_string(path).split("\n")
		for i in range(lines.size() - 1, -1, -1):
			if lines[i].begins_with(start) and lines[i].contains(part) and (also == "" or lines[i].contains(also)):
				return " (%s:%d)" % [path, i + 1]
	return ""


# The values this scene saves for its scripted nodes that no node takes. The scene's state lists every saved key, also the
# ones the node drops, and for a node of an instanced or inherited scene only what this scene changes.
func _lost_in_nodes(scene: PackedScene, top: Node) -> PackedStringArray:
	var lost := PackedStringArray()
	if _has_missing_type(scene, {}):
		return lost
	var state := scene.get_state()
	var count := {}
	for i in state.get_node_count():
		count[state.get_node_path(i)] = count.get(state.get_node_path(i), 0) + 1
	for i in state.get_node_count():
		var path := state.get_node_path(i)
		var node := top.get_node_or_null(path)
		# Two nodes saved under one name: Godot renames the second, so the path does not say which is which.
		if node == null or count[path] > 1:
			continue
		var values := {}
		for p in state.get_node_property_count(i):
			values[str(state.get_node_property_name(i, p))] = state.get_node_property_value(i, p)
		if values.has("script") and values["script"] != node.get_script():
			continue  # _init gave it another script, or another node has its name
		var unknown := _not_taken(node, values)
		if not unknown.is_empty():
			var at := str(path).trim_prefix("./")
			lost.append("node %s keeps %s, which %s no longer has" % [str(top.name) if at == "." else at, ", ".join(unknown), _class_of(node)])
	return lost


# Whether the scene, or one it instances or inherits, has a node of a class this Godot lacks (an extension that is not
# installed): a plain node stands in for it, without its properties.
func _has_missing_type(scene: PackedScene, seen: Dictionary) -> bool:
	if scene == null or seen.has(scene):
		return false
	seen[scene] = true
	var state := scene.get_state()
	for i in state.get_node_count():
		var type := state.get_node_type(i)
		if (type != &"" and not ClassDB.class_exists(type)) or _has_missing_type(state.get_node_instance(i), seen):
			return true
	return false


# The same for the scripted [sub_resource] parts of a text file. The loaded file does not list the keys it dropped, so they
# come from the text; Godot's cache gives the object of each part by its id.
func _lost_in_sub_resources(path: String, sections: Array[Dictionary]) -> PackedStringArray:
	var lost := PackedStringArray()
	var scripted := sections.filter(func(section: Dictionary) -> bool: return section["tag"] == "sub_resource" and section["keys"].has("script"))
	if scripted.is_empty() or not ResourceLoader.has_method("get_cached_ref"):  # Godot 4.4+
		return lost
	# _check loaded the file past the cache and reported its errors; this load is only for the parts, which live as long as it.
	var holder := ResourceLoader.load(path)
	if holder == null:
		return lost
	for section: Dictionary in scripted:
		var part: Resource = ResourceLoader.call("get_cached_ref", "%s::%s" % [path, section["id"]])
		if part == null:
			continue
		var unknown := _not_taken(part, section["keys"])
		if not unknown.is_empty():
			lost.append("sub-resource %s keeps %s, which %s no longer has" % [section["id"], ", ".join(unknown), _class_of(part)])
	return lost


# The saved keys a scripted object has no property for. Silent about what cannot be judged: an object without a running
# script, one whose script has _set (it may take any key), and keys with a slash, which Godot's classes make up as they go
# (metadata/, theme_override_colors/, shader_parameter/).
func _not_taken(object: Object, values: Dictionary) -> PackedStringArray:
	var unknown := PackedStringArray()
	var script: Script = object.get_script()
	if script == null or not script.instance_has(object) or _has_set(object):
		return unknown
	var known := {}
	for property in object.get_property_list():
		known[property["name"]] = true
	for key: String in values:
		if not known.has(key) and not key.contains("/") and not _takes(object, key, values[key]) and not _reads(object, key):
			unknown.append(key)
	return unknown


# Whether assigning the key works: an old name a Godot class still accepts and a C# member without [Export] are in no
# property list. A failed assignment is a script error that ends this function, so it returns false.
func _takes(object: Object, key: String, value: Variant) -> bool:
	object[key] = value
	return true


# Whether the object still has the member although it refused the value: a C# setter that throws, here outside the tree.
# Reading a method's name gives a Callable, which is no value.
func _reads(object: Object, key: String) -> bool:
	return key in object and not object.has_method(key)


func _has_set(object: Object) -> bool:
	return object.has_method("_set") or object.has_method("_Set")  # GDScript, C#


# The parts of a text scene or resource: {tag, id, keys}, keys with their first line of text as the value. Lines inside a
# string that spans lines (a built-in script, a shader, a long text) are neither parts nor keys.
func _text_sections(path: String) -> Array[Dictionary]:
	var sections: Array[Dictionary] = []
	var header := RegEx.create_from_string("^\\[(gd_scene|gd_resource|ext_resource|sub_resource|resource|node|connection|editable)\\b")
	var id := RegEx.create_from_string(" id=\"?([^\"\\] ]+)")
	var key_line := RegEx.create_from_string("^([A-Za-z_][A-Za-z0-9_/]*) = ")
	var in_string := false
	for line in FileAccess.get_file_as_string(path).split("\n"):
		if not in_string:
			var part := header.search(line)
			var found := key_line.search(line)
			if part:
				var part_id := id.search(line)
				sections.append({"tag": part.get_string(1), "id": part_id.get_string(1) if part_id else "", "keys": {}})
			elif found and not sections.is_empty():
				sections[-1]["keys"][found.get_string(1)] = line.substr(found.get_end())
		in_string = _ends_in_string(line, in_string)
	return sections


func _ends_in_string(line: String, in_string: bool) -> bool:
	var at := 0
	while true:
		var quote := line.find("\"", at)
		if quote < 0:
			return in_string
		if in_string:
			var slashes := 0
			while quote - slashes > at and line[quote - slashes - 1] == "\\":
				slashes += 1
			if slashes % 2 == 0:
				in_string = false
		else:
			# Only up to the quote: searching the rest of the line at every quote is slow on a long array.
			if line.substr(at, quote - at).contains(";"):
				return false
			in_string = true
		at = quote + 1
	return in_string


func _class_of(object: Object) -> String:
	var script: Script = object.get_script()
	if script:
		var name := script.get_global_name()
		if name != "":
			return name
		return "its built-in script" if script.resource_path.contains("::") else script.resource_path.get_file()
	return object.get_class()
