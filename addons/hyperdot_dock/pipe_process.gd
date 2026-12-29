@tool
extends RefCounted
## A program running beside the editor. Its pipes are read and written on background threads; call poll() every frame to
## receive its lines on the main thread.

signal line_received(text: String, is_error: bool)
signal exited

## Runs a program and, once it has ended, goes on taking its input: on Linux and macOS the system ends a Godot before 4.6
## that writes to a program that has gone.
## Before, it closes the files of the editor that the program would inherit. The other end of its own input is among them: it
## would not notice that the editor has gone, and stay behind when that crashes.
const WRAPPER := "[ \"$BASH_VERSION\" ] && for n in /dev/fd/*; do n=${n##*/}; [ $n -gt 2 ] && eval \"exec $n>&-\"; done; \"$0\" \"$@\"; exec cat > /dev/null 2>&1"

## Any file will do.
const GUARD_FILE := "res://project.godot"

## How long a program's pipes may stay open after it closed its output or was told to end: a program that it started and
## that lives on can hold them.
const GRACE_MSEC := 2500
const JOIN_MSEC := 500

## Files kept open for `_guard_handle_0`.
static var _guards: Array[FileAccess] = []
## Runs whose threads still wait for a pipe that something else holds open. Kept, as a thread must not outlive its object.
static var _abandoned: Array[Run] = []

var _run: Run


## One start of the program, with what its threads use: a late one cannot disturb the next start.
class Run:
	extends RefCounted

	var pid := -1
	var stdio: FileAccess
	var stderr: FileAccess
	var threads: Array[Thread] = []
	var mutex := Mutex.new()
	var wake_writer := Semaphore.new()
	var lines: Array = []
	var outbox: Array[PackedByteArray] = []
	var is_output_done := false
	var is_errors_done := false
	var is_closing := false
	## When it must be over, in the clock's milliseconds; 0 while nothing says that it ends.
	var deadline := 0


	func read(pipe: FileAccess, is_error: bool) -> void:
		var pending := PackedByteArray()
		while true:
			# As many bytes as are waiting; none means the other end has closed. get_line() would read a picture byte by byte.
			var piece := pipe.get_buffer(65536)
			var end := piece.rfind(10)
			if end >= 0:
				pending.append_array(piece.slice(0, end))
				_queue_lines(pending.get_string_from_utf8(), is_error)
				pending = piece.slice(end + 1)
			else:
				pending.append_array(piece)
			if piece.is_empty():
				break
		_queue_lines(pending.get_string_from_utf8(), is_error)
		mutex.lock()
		if is_error:
			is_errors_done = true
		else:
			is_output_done = true
		mutex.unlock()


	func _queue_lines(text: String, is_error: bool) -> void:
		mutex.lock()
		for line in text.split("\n", false):
			lines.append([line.trim_suffix("\r"), is_error])
		mutex.unlock()


	func write() -> void:
		while true:
			wake_writer.wait()
			mutex.lock()
			var messages := outbox
			outbox = []
			var must_end := is_closing
			mutex.unlock()
			if must_end:
				return
			for message in messages:
				stdio.store_buffer(message)
				stdio.flush()


func start(executable: String, arguments: PackedStringArray) -> Error:
	if _run:
		return ERR_ALREADY_IN_USE
	if OS.get_name() != "Windows":
		arguments = PackedStringArray(["-c", WRAPPER, executable]) + arguments
		executable = "/bin/bash" if FileAccess.file_exists("/bin/bash") else "/bin/sh"
	var info := OS.execute_with_pipe(executable, arguments, true)
	if info.is_empty():
		return FAILED
	_run = Run.new()
	_run.pid = info.pid
	_run.stdio = info.stdio
	_run.stderr = info.stderr
	for work: Callable in [_run.read.bind(_run.stdio, false), _run.read.bind(_run.stderr, true), _run.write]:
		var thread := Thread.new()
		thread.start(work)
		_run.threads.append(thread)
	return OK


func is_running() -> bool:
	return _run != null


## Sends one line of JSON to the program's input.
func send(message: Dictionary) -> bool:
	if _run == null or not OS.is_process_running(_run.pid):
		return false
	_run.mutex.lock()
	var can_send := not _run.is_output_done
	if can_send:
		_run.outbox.append((_to_json(message) + "\n").to_utf8_buffer())
	_run.mutex.unlock()
	if can_send:
		_run.wake_writer.post()
	return can_send


## Ends the program and what it started. Its last lines and `exited` still come.
func kill() -> void:
	if _run == null:
		return
	if _run.deadline == 0:
		_run.deadline = Time.get_ticks_msec() + GRACE_MSEC
	if not OS.is_process_running(_run.pid):
		return
	if OS.get_name() == "Windows":
		OS.execute("taskkill", ["/PID", str(_run.pid), "/T", "/F"])
		return
	for pid in _descendants():
		OS.kill(pid)


## Delivers the lines read since the last call, then `exited` once the program is gone.
func poll() -> void:
	if _run == null:
		return
	var run := _run
	run.mutex.lock()
	var lines := run.lines
	run.lines = []
	var is_done := run.is_output_done and run.is_errors_done
	if run.is_output_done and run.deadline == 0:
		run.deadline = Time.get_ticks_msec() + GRACE_MSEC
	run.mutex.unlock()
	for line in lines:
		line_received.emit(line[0], line[1])
		# Who receives a line may end this program and start the next one, whose lines these are not.
		if _run != run:
			return
	if is_done or run.deadline and Time.get_ticks_msec() > run.deadline:
		_close()
		exited.emit()


## Ends the program without an `exited`. Safe to call twice.
func shutdown() -> void:
	kill()
	_close()


func _close() -> void:
	if _run == null:
		return
	var run := _run
	_run = null
	run.mutex.lock()
	run.is_closing = true
	run.mutex.unlock()
	run.wake_writer.post()
	var end := Time.get_ticks_msec() + JOIN_MSEC
	while run.threads.any(func(thread: Thread) -> bool: return thread.is_alive()) and Time.get_ticks_msec() < end:
		OS.delay_msec(2)
	if OS.is_process_running(run.pid):
		OS.kill(run.pid)
	if run.threads.any(func(thread: Thread) -> bool: return thread.is_alive()):
		_abandoned.append(run)
		return
	for thread in run.threads:
		thread.wait_to_finish()
	run.stdio = null
	run.stderr = null
	_guard_handle_0()


## Closing a program's error output, Godot 4.4 on Linux and macOS closes the editor's file handle 0 too. The next program
## would get that number for its input, and lose it when another one ends. An open file that is never used takes it instead.
static func _guard_handle_0() -> void:
	if Engine.get_version_info().hex < 0x040500 and OS.get_name() != "Windows":
		_guards.append(FileAccess.open(GUARD_FILE, FileAccess.READ))


## The program and all it started, without the shell that keeps its input open. On Linux and macOS.
func _descendants() -> Array[int]:
	var family: Array[int] = [_run.pid]
	var output := []
	OS.execute("ps", ["-A", "-o", "pid=,ppid="], output)
	var children := {}
	for line in str(output[0] if output else "").split("\n", false):
		var ids := line.split(" ", false)
		if ids.size() == 2:
			children.get_or_add(ids[1].to_int(), []).append(ids[0].to_int())
	var index := 0
	while index < family.size():
		family.append_array(children.get(family[index], []))
		index += 1
	return family.slice(1)


## JSON as the standard has it. Godot leaves control characters as they are, such as the colours in text from a terminal, and
## writes "\v", which other programs refuse.
static func _to_json(message: Dictionary) -> String:
	var text := JSON.stringify(message)
	if text.contains("\\v"):
		text = _replace_all(RegEx.create_from_string("\\\\\\\\|\\\\v"), text, func(found: String) -> String: return "\\u000b" if found == "\\v" else found)
	return _replace_all(RegEx.create_from_string("[\\x01-\\x1f]"), text, func(found: String) -> String: return "\\u%04x" % found.unicode_at(0))


static func _replace_all(pattern: RegEx, text: String, change: Callable) -> String:
	var pieces := PackedStringArray()
	var from := 0
	for found in pattern.search_all(text):
		pieces.append(text.substr(from, found.get_start() - from))
		pieces.append(change.call(found.get_string()))
		from = found.get_end()
	pieces.append(text.substr(from))
	return "".join(pieces)
