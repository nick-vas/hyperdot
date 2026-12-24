Fixed: the GDScript playtest tracker's GUT tests (`examples/gdscript/test/test_playtest_tracker.gd`) deleted the files in
the game's root folder, `project.godot` among them, when `playtest_tracker.gd` did not compile. The clean-up now deletes
only its own `user://playtests-test-*` folder. A game that copied the test should copy the new version (#580).
