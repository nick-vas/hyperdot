# Prototypes for design 07

| File | What it is |
|---|---|
| `hyperdot.patch` | the second look: `editcheck_names.gd`, its call in `editcheck.gd`, the two lines in `hooks/edit-check.ps1`, the job pattern and the test cases. Against `964115a`; apply with `git apply` in a copy of the kit |
| `godot_warnings.gd` | the core of the optional `lint` runner: Godot's own warnings, headless |

Both need Godot 4.5 or later (`Logger`).

```powershell
pwsh tests/Test-EditCheck.ps1                # GODOT_BIN set
pwsh tests/Test-StrictWarnings.ps1           # needs a display (xvfb-run on Linux)
pwsh tests/Get-CoverageMap.ps1               # writes docs/coverage.md, which must have the new tool
godot --headless --path <game> --script <folder>/godot_warnings.gd -- res://a.gd res://b.gd
```

Not in it: the docs, the changelog fragment, the new `docs/coverage.md`, and the runner around `godot_warnings.gd`. Run on Linux only.
