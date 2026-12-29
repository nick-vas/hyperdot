## Loads every entry of a YARD registry behind a loading screen, and ends even when a file is missing.
class_name RegistryLoader
extends Node

signal progressed(share: float)                                   ## 0 to 1; reaches 1 whatever failed.
signal finished(resources: Dictionary, failed: Array[StringName]) ## failed: the ids that did not load.

var _tracker: Registry.RegistryLoadTracker


func start(registry: Registry) -> void:
	_tracker = registry.load_all_threaded_request()
	set_process(true)


func _ready() -> void:
	set_process(_tracker != null)


func _process(_delta: float) -> void:
	# Not tracker.progress >= 1: an entry that failed never counts there, so a loading screen would wait for ever.
	var status := _tracker.status
	var waiting := 0
	var failed: Array[StringName] = []
	for id: StringName in status:
		match status[id]:
			ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				waiting += 1
			ResourceLoader.THREAD_LOAD_LOADED:
				pass
			_:
				failed.append(id)
	progressed.emit(1.0 - float(waiting) / maxi(status.size(), 1))
	if waiting == 0:
		set_process(false)
		finished.emit(_tracker.resources, failed)
