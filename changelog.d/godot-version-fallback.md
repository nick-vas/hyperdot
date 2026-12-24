Fixed: a game saved by a Godot the kit has no version for (4.3 or older, or newer than the kit's own) was tested on the kit's Godot without a word.
`detect`, `doctor` and every command that starts Godot now warn with both versions (`godotFallback` in the JSON, an annotation
on GitHub), and `doctor` accepts a `GODOT_BIN` of the game's own minor. Choose the version with `-GodotVersion` (#537).
