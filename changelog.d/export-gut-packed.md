Fixed: `export` fails each time on the same engine error. Godot prints what is wrong with a scene only when it converts it,
so a second export, or the retry after a crash, took the scene from the cache and passed. A preset that packs GUT, whose own scene causes such an
error, now gets a warning and an error with the `exclude_filter` line that leaves it out (#544).
