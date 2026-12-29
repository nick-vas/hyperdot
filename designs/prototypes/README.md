# Prototypes

Working parts of the designs, not finished changes. Each folder's README says what is in it and what is missing. All of it was run on Linux only, with Godot 4.8, .NET 10 and PowerShell 7.6.

**To try every kit change at once**, in a copy of Hyperdot at `964115a`. `$P` is this folder and `$K` the copy:

```bash
cp $P/02-planter/GdStatements.ps1 $P/03-gdscript-coverage/GdCoverage.ps1 $K/ci/godot/lib/
cp $P/03-gdscript-coverage/cover.gd $K/ci/godot/tools/
cp -r $P/04-scene-merges/orphan-fixture $K/tests/
for p in 02-planter/PlantedBugs 02-planter/example-tests 02-sync-seeds/Replay 03-gdscript-coverage/hyperdot \
         04-scene-merges/validate 04-scene-merges/init-scene-merge 06-architecture-rules/hyperdot 07-editcheck-names/hyperdot \
         08-flows/hyperdot 12-content-and-world/kit-fixes 09-addon-smoke/licences 13-newer-saves/kit-fix
do git -C $K apply $P/$p.patch || break; done
```

The order matters: `02-planter/PlantedBugs` comes before `03`, and `12` before `09`. Copy the files first: without the two libraries no command of the patched kit starts.
Then run `tests/Get-CoverageMap.ps1`, which writes `docs/coverage.md` again.
