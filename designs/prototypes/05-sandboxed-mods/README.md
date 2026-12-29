# Prototype for design 05: script mods in godot-sandbox

| File | What it is |
|---|---|
| `sandboxed_mods.gd` | The mod loader, class `SandboxedMods`: restrictions on, limits, a clock for slow mods, safe start after a crash |
| `hostile_mods.gd` | Class `HostileMods`: 14 scripts that try what a mod may not do. `run()` returns what got through or did not compile |
| `test_hostile_mods.gd` | The GUT tests a game copies |

**Needs:** Godot 4.8, [godot-sandbox](https://github.com/libriscv/godot-sandbox) 0.62 in `addons/godot_sandbox` and GUT 9.x in `addons/gut`.

**Run it:** copy the first two files to `res://modding/` (one attack names that folder) and the test to `res://test/`. Then:

```bash
godot --headless --path <game> --import        # Godot 4.8 can abort the first time with this add-on; run it again
godot --headless --path <game> -s addons/gut/gut_cmdln.gd -gdir=res://test -gexit
```

Six tests pass. To see that they can fail, delete the line `mod.set("restrictions", true)`: no mod loads. Delete the check below
`_restrict(mod, id)` as well: the test names ten attacks that got through. That run starts a harmless program and writes one file to
`user://`.

**Tested** on Linux x86_64 only, with the standard and the .NET build of Godot 4.8. **What it does not do:** stop a mod from using up
memory and crashing the game, run in an exported game, or replace a security audit.
