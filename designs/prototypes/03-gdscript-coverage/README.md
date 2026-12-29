# Prototype for design 03, part A

| File | What it is |
|---|---|
| `GdCoverage.ps1` | the marks, the second GUT run and the Cobertura file; goes to `ci/godot/lib/` |
| `cover.gd` | the collector in the marked copy; goes to `ci/godot/tools/` |
| `hyperdot.patch` | the library in `hyperdot.ps1`'s list, the call before `Merge-Coverage`, and the `no-coverage` check of `tests/Test-ErrorCodes.ps1` |
| `edge.gd` | a script with the forms that are easy to get wrong, for the self-test to come |

Needs Godot 4.8, PowerShell 7.6 and the .NET SDK (for reportgenerator). Tried on Linux only. `Get-GdStatements` and the fix for strings are in design 02's prototype, so that goes first. In a copy of the kit at `964115a`:

```powershell
Copy-Item ../02-planter/GdStatements.ps1, GdCoverage.ps1 <kit>/ci/godot/lib/
Copy-Item cover.gd <kit>/ci/godot/tools/
git -C <kit> apply <prototypes>/02-planter/PlantedBugs.patch
git -C <kit> apply <prototypes>/03-gdscript-coverage/hyperdot.patch
pwsh <kit>/ci/godot/hyperdot.ps1 test -Project <kit>/examples/gdscript -Runners gut -Coverage
```

Not in it: `tests/Test-GdCoverage.ps1`, the docs and skills, lambdas written as arguments (their lines are not counted). 2dog has no prototype file: the design describes the setup that worked.
