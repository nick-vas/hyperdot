# Prototype for design 01

| File | What it is | Goes to |
|---|---|---|
| `New-BannedSymbols.ps1` | writes the list from the .NET and Godot assemblies | `ci/godot/tools/` |
| `BannedSymbols.txt` | the list it wrote for .NET 10 and Godot 4.8, 316 entries | `ci/godot/templates/determinism/` |
| `SimRules.ps1` | `Add-SimulationRules`, what `init -Simulation` would call | `ci/godot/lib/` |
| `lines/` | the 71 test lines (`//#` marks one, `//#-` a harmless one) and `Measure-Lines.ps1`, which counts what both checks flag | the test of design 01 |

Needs PowerShell 7.6 and the .NET 10 SDK; the first build downloads the analyzer package from NuGet.

```powershell
./New-BannedSymbols.ps1 -GodotSharp <GodotSharp.dll> -Out <file>     # the DLL: ~/.nuget/packages/godotsharp/<version>/lib/<framework>/
./lines/Measure-Lines.ps1 -Kit <a copy of the kit>
. ci/godot/lib/Common.ps1; . ci/godot/lib/Init.ps1; . ci/godot/lib/SimRules.ps1; Add-SimulationRules <project> @('sim')
```

Not in it: the `-Simulation` switch of `init`, the entry in `architecture.json`, `doctor`'s check, the self-test. Run on Linux only.
