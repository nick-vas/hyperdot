# What every load script extends: run() checks the add-on the way a game uses it, and prints through these.
extends Node


func _ready() -> void:
	await get_tree().process_frame
	await run()
	print("[smoke] done")
	get_tree().quit()


func run() -> void:
	pass


func check(good: bool, what: String) -> void:
	print("[smoke] %s %s" % ["ok" if good else "fail", what])


## A fault docs/addons.md tells of: named in the pin, so that the day it is gone is noticed.
func fault(happens: bool, id: String) -> void:
	if happens:
		print("[smoke] fault " + id)


func frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame
