# Prototype for design 08

`hyperdot.patch` holds `wait_signal`, `text:` and the two pictures, a menu scene, 15 flows and the changes to `Test-Flows.ps1` and `Test-ShotFlow.ps1`. Against `964115a`; apply it with `git apply` in a copy of the kit.

```powershell
pwsh tests/Test-Flows.ps1                    # needs Godot (GODOT_BIN)
pwsh tests/Test-ShotFlow.ps1                 # and a display (xvfb-run on Linux)
```

Not in it: the skill text, `docs/json.md`, `docs/self-tests.md` and the changelog fragment. Run on Linux only.
