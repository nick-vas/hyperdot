Added: after an edit, the plugin's hook also names a method or property that a value of a known type cannot have, such as `sprite.set_texure()` or Godot 3's `scene.instance()`.
Such a script compiles and fails only when the line runs. The hook says which name is meant when one is near. It needs Godot 4.5 or later and never blocks; `HYPERDOT_EDIT_CHECK=off` turns the whole check off, as before.
