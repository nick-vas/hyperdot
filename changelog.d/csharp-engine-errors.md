Changed: a gdUnit4Net run fails when Godot prints an error during the tests, as a GDScript run does: an exception in a signal handler or a `GD.PushError` used to leave it green.
The failure is `gdUnit4 (engine errors)`, with each error's file and line where Godot names them; a quarantined test does not excuse it. If your C# tests cause errors on purpose, name them in
`HYPERDOT_IGNORE_ERRORS` (a regex), or the run turns red with this version.
