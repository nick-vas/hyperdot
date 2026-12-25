# Plays every *.flow.json in the project against the real scene tree, headless. Run by the "flows" runner:
#   godot --headless --path <project> -s <this file> -- [name filter]
# flow_player.gd plays each one. Each flow is wrapped in marker lines; the runner attributes any ERROR printed in between to
# that flow. The format is in .agents/skills/ui-flows/SKILL.md.
extends SceneTree

const FlowPlayer = preload("flow_player.gd")
const StandIn = preload("stand_in.gd")
const SKIP_DIRS := ["res://addons", "res://.godot"]


func _initialize() -> void:
	StandIn.add(self)
	var filter := ""
	var user_args := OS.get_cmdline_user_args()
	if user_args.size() > 0:
		filter = user_args[0]
	# The engine sizes the root window during its first frame, which would undo the first flow's start size.
	await process_frame
	var player := FlowPlayer.new()
	player.begin(self)
	var files: Array[String] = []
	_collect("res://", files)
	files.sort()
	var ran := 0
	for path in files:
		if filter != "" and not path.contains(filter):
			continue
		ran += 1
		print("@@flow begin %s" % path)
		await player.play(path)
		await player.clean_up(path)
		print("@@flow end %s %s" % [path, player.failure if player.failure else "ok"])
	player.end()
	print("@@flow done %d" % ran)
	quit(0)


func _collect(dir: String, files: Array[String]) -> void:
	if dir in SKIP_DIRS or FileAccess.file_exists(dir.path_join(".gdignore")):
		return
	for sub in DirAccess.get_directories_at(dir):
		if not sub.begins_with("."):
			_collect(dir.path_join(sub), files)
	for file in DirAccess.get_files_at(dir):
		if file.ends_with(".flow.json"):
			files.append(dir.path_join(file))
