extends Node
## Hyperdot's collector for GDScript coverage: one byte a statement, set by the marks in a throwaway copy of the game.
static var n: PackedByteArray = PackedByteArray()


static func _static_init() -> void:
	var _size: int = n.resize(1)   # Invoke-GutCoverage writes the number of statements here


func _exit_tree() -> void:
	var file: FileAccess = FileAccess.open(OS.get_environment("HYPERDOT_COVER"), FileAccess.WRITE)
	if file:
		var _stored: bool = file.store_buffer(n)
		file.close()
