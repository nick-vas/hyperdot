# Prototype for design 02, parts A to D

| File | What it is |
|---|---|
| `GdStatements.ps1` | new library, goes to `ci/godot/lib/`. Design 03 uses the same file |
| `PlantedBugs.patch` | statements and `true`/`false` as bugs, several copies at once, strings over several lines; the new file in `hyperdot.ps1`'s list; the new checks in `tests/Test-PlantedBugs.ps1` |
| `example-tests.patch` | four tests for lines of the two examples that no test needed |

Needs PowerShell 7.6 and Godot 4.8, and the .NET 10 SDK for the C# part. Tried on Linux only. In a copy of the kit at `964115a`:

```powershell
Copy-Item GdStatements.ps1 <kit>/ci/godot/lib/      # first: without it every command of the patched kit stops at the start
git -C <kit> apply <this folder>/PlantedBugs.patch
git -C <kit> apply <this folder>/example-tests.patch
pwsh <kit>/tests/Test-PlantedBugs.ps1                # -NoGodot for the parts that need no game, -NoCSharp
pwsh <kit>/ci/godot/hyperdot.ps1 test -Project <kit>/examples/gdscript -Runners gut -PlantBugs 100 -PlantIn all
```

Copies: half the cores, at most 4. `HYPERDOT_PLANT_JOBS` sets another number.

Not in it: the texts in `docs/`, the skills, the changelog and `docs/coverage.md`.
