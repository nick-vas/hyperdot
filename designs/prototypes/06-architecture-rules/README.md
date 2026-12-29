# Prototype for design 06

`hyperdot.patch` holds the four rules in `ci/godot/lib/Architecture.ps1`, their fixtures, the edits to three older fixtures, one new claim in `Test-EngineClaims.ps1` and the new scan pin. Against `964115a`; apply it with `git apply` in a copy of the kit.

```powershell
pwsh tests/Test-ArchitectureFixtures.ps1     # no Godot
pwsh tests/Test-Structure.ps1                # no Godot
pwsh tests/Test-EngineClaims.ps1             # needs Godot (GODOT_BIN)
```

Not in it: the rows in `docs/reference.md` and `docs/self-tests.md`, the changelog fragment, the sentences in the four skills. Run on Linux only. Another patch that changes the architecture scan needs a new pin: `tests/Test-Structure.ps1 -UpdatePin`.
