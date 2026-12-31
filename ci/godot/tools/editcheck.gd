# Loads one script, scene, resource or shader and checks that a script or shader compiles. A scene is loaded, not instantiated: loading
# compiles its scripts and reports a missing reference, and instantiating would run its nodes' _init and _ready from a hook
# that starts without being asked. Some project code runs all the same: Godot starts the autoloads (whose names the scripts need to
# compile), loading a script runs its static initialisers, and loading a custom resource creates it (_init and setters). Run by the plugin's edit hook (hooks/edit-check.ps1) after each edit, so a broken file is reported when it breaks and not at the end
# of the turn:
#   godot --headless --path <project> -s <this file> -- res://path/to/file.gd
# It is validate.gd for one file (the same loads and script check, without instantiating scenes or the stale-key and
# shader passes), so it costs about the engine's start-up (0.2 s), plus at most about a second when editcheck_names.gd has
# names to look up in the project's scripts. Exit code 1 and a "@@editcheck" line when the file is broken.
extends SceneTree


func _initialize() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size() != 1:
		print("@@editcheck usage: -- res://path")
		quit(2)
		return
	# editcheck_names.gd listens from the start: a script that compiled with an engine error gets no second look, so the error is not lost.
	var names: Object = null
	if args[0].ends_with(".gd") and ClassDB.class_exists("Logger"):
		@warning_ignore("unsafe_cast", "unsafe_method_access")
		names = (load((get_script() as Script).resource_path.get_base_dir().path_join("editcheck_names.gd")) as Script).new()
		OS.call("add_logger", names)
	var problem: String = _check(args[0])
	if problem != "":
		print("@@editcheck %s: %s" % [args[0], problem])
	elif names != null and names.get("errors") == 0:
		# From here the engine's own lines are not the file's fault: the hook reads only the names.
		print("@@editcheck second look")
		@warning_ignore("unsafe_cast")
		var found: Array[String] = names.call("look", args[0]) as Array[String]
		for line: String in found:
			print("@@editcheck name %s:%s" % [args[0], line])
	quit(1 if problem != "" else 0)


func _check(path: String) -> String:
	if not FileAccess.file_exists(path):
		return "file not found"
	var resource: Resource = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if resource == null:
		return "failed to load"
	if resource is Script:
		var script: Script = resource as Script
		var abstract: bool = script.has_method("is_abstract") and script.call("is_abstract")
		if not script.can_instantiate() and not abstract:
			return "script does not compile"
	elif resource is Shader:
		# Loading does not compile a shader headless; asking for its uniforms does, and prints SHADER ERROR if it is broken
		# (validate.gd does the same, with different text so no compile cache can skip it).
		var fresh: Shader = Shader.new()
		fresh.resource_path = path + ".validate"  # an #include "x.gdshaderinc" is looked for beside this path, when the code is set
		fresh.code = (resource as Shader).code + "\n// validate\n"
		var _uniforms: Array = fresh.get_shader_uniform_list()
	return ""
