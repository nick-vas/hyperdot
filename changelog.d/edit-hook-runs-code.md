Fixed: the documentation said that no project code runs from the plugin's edit hook. Some does: Godot starts the game's
autoloads, and loading a script runs its static variables' initialisers and `_static_init()`. `docs/reference.md` and `SECURITY.md` now
say what runs and how to turn it off, and `Test-EditCheck.ps1` holds it (#667)
