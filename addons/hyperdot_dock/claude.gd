@tool
extends Node
## Claude Code running beside the editor: starts it, sends it messages and requests, and hands on what it says.

## Every message from Claude Code but the answers to `ask`, as its stream-json format has it.
signal said(message: Dictionary)
## The program ended by itself; `reason` is the last it wrote to its error output.
signal ended(reason: String)
signal refused(reason: String)

const PipeProcess := preload("pipe_process.gd")
## Godot MCP tools that only look.
const READ_ONLY_TOOLS := ["get_project_info", "get_scene_tree", "check_scripts", "get_godot_version", "list_projects", "get_uid", "get_debug_output"]

var session_id := ""

var _process_ := PipeProcess.new()
var _answers := {}
var _errors := PackedStringArray()


func _ready() -> void:
	_process_.line_received.connect(_on_line)
	_process_.exited.connect(func() -> void: ended.emit("\n".join(_errors.slice(-5))))


func _process(_delta: float) -> void:
	_process_.poll()


func is_running() -> bool:
	return _process_.is_running()


func start(program: String, options: PackedStringArray) -> Error:
	# Lets Claude Code put files back as they were before a message.
	OS.set_environment("CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING", "1")
	var arguments := PackedStringArray(["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages", "--permission-prompt-tool", "stdio"])
	arguments.append_array(options)
	arguments.append("--allowedTools")
	for tool in READ_ONLY_TOOLS:
		arguments.append_array(["mcp__plugin_godot_godot__" + tool, "mcp__godot__" + tool])
	_answers.clear()
	_errors.clear()
	return _process_.start(program, arguments)


## Sends a message as the user; `id` names it for `rewind_files`.
func send(content: Array, id: String) -> bool:
	return _process_.send({"type": "user", "uuid": id, "message": {"role": "user", "content": content}})


## Puts a request to Claude Code itself, not to the model. `on_answer` gets its answer, and is not called on a refusal.
func ask(request: Dictionary, on_answer := Callable()) -> void:
	var id := "dock-%d-%d" % [Time.get_ticks_usec(), _answers.size()]
	_answers[id] = on_answer
	if not _process_.send({"type": "control_request", "request_id": id, "request": request}):
		_answers.erase(id)


## Answers a request Claude Code made.
func answer(request_id: String, response: Dictionary) -> void:
	_process_.send({"type": "control_response", "response": {"subtype": "success", "request_id": request_id, "response": response}})


func refuse(request_id: String, reason: String) -> void:
	_process_.send({"type": "control_response", "response": {"subtype": "error", "request_id": request_id, "error": reason}})


func kill() -> void:
	_process_.kill()


func shutdown() -> void:
	_process_.shutdown()


func _on_line(text: String, is_error: bool) -> void:
	var json := JSON.new()
	if is_error or json.parse(text) != OK or not json.data is Dictionary:
		_errors.append(text)
		return
	var message: Dictionary = json.data
	if message.get("session_id"):
		session_id = message.session_id
	if message.get("type") != "control_response":
		said.emit(message)
		return
	var response: Dictionary = message.get("response", {})
	var on_answer: Callable = _answers.get(str(response.get("request_id", "")), Callable())
	_answers.erase(str(response.get("request_id", "")))
	if response.get("subtype") != "success":
		refused.emit(str(response.get("error", "")))
	elif on_answer.is_valid():
		var given: Variant = response.get("response")
		on_answer.call(given if given is Dictionary else {})


static func new_id() -> String:
	var hex := Crypto.new().generate_random_bytes(16).hex_encode()
	return "%s-%s-4%s-8%s-%s" % [hex.left(8), hex.substr(8, 4), hex.substr(13, 3), hex.substr(17, 3), hex.right(12)]
