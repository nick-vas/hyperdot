extends Node
## Hyperdot's collector for GDScript coverage: one byte a statement, set by the marks in a throwaway copy of the game.
static var n := PackedByteArray()


static func _static_init() -> void:
	n.resize(1)   # Invoke-GutCoverage writes the number of statements here


func _exit_tree() -> void:
	var file := FileAccess.open(OS.get_environment("HYPERDOT_COVER"), FileAccess.WRITE)
	if file:
		file.store_buffer(n)
		file.close()
