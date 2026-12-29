# Banned calls in C# simulation code

A game with lockstep, rollback or replays needs a simulation that gives the same result on every machine. Hyperdot already flags calls that break this, by matching text line by line. In C# that misses anything written in an unusual way: an alias, `using static`, `new(3)`, a call split over two lines. With this change a C# game (or a class library beside it) can ask for the check to be made by the compiler. One command sets it up for named folders, and a forbidden call there no longer builds. The error names the line and says what to use instead.

## Decision

- **Adopt** Microsoft's `Microsoft.CodeAnalysis.BannedApiAnalyzers` (MIT, 5.6.0) as an **optional package in the user's project**, with a list of forbidden calls shipped by the kit.
- **Off by default.** `init -Simulation <folder>` turns it on for the folders named. `doctor` mentions it when a game would profit.
- **An error, not a warning**, inside those folders. A warning is invisible to `-Json` users (the kit reads only error lines from a build log, `ci/godot/lib/Common.ps1:1410`) and disappears on the next incremental build. Someone who names a folder as simulation wants to be stopped.
- **`Find-NondeterministicCall` stays.** It covers GDScript, and the one C# case the package cannot see: `foreach` over a `Dictionary` or `HashSet`.
- **Not done:** an analyzer of our own, turning the check on without being asked, a baseline of old findings, changing the C# patterns of the existing rule. The GDScript gaps in `docs/cheetah.md` (item 2; the file is on the branch `claude/cheetah-comparison`, not on `main`) are a separate change.

## Today

- The rule is `Find-NondeterministicCall` (`ci/godot/lib/Architecture.ps1:246`), called at `:357` for files under a folder of `architecture.json`'s `simulation` list (`Test-SimulationPath`, `:264`). It is a warning unless `architecture.json` says `error`.
- It reads only scripts under the Godot project folder (`Get-ArchitectureScripts`, `:280`). A class library beside it, such as `examples/csharp/src/Example.Core`, is **never checked**, although that is where `determinism` tells people to put their simulation.
- `:357` passes the raw line, so text in a string or after `//` is flagged too.
- Build errors already reach the user: `Get-DotnetDiagnostics` (`ci/godot/lib/Common.ps1:1410`) turns them into `diagnostics[]` with `build-failed` (`docs/json.md:45`). RS0030 needs no new parsing.
- `init` edits a csproj before `</Project>` and keeps its line endings: `Add-KitCompileExclusion` (`ci/godot/lib/Init.ps1:239`).

Measured on 71 test lines (`prototypes/01-banned-apis/lines/`): 68 that break determinism, called directly, in disguise or through something else, and 3 that are harmless.

| | Kit rule | Analyzer with the list below (316 entries) |
|---|---|---|
| Forbidden lines flagged, of 68 | 22 | 52 |
| Harmless lines flagged, of 3 | 2: a `nameof`, a string | 1: a `nameof` |
| Alias, `using static`, `new(3)`, method group, call over two lines, `Lazy<Random>`, escaped names | none | all |
| `Guid.NewGuid`, `Parallel`, `Task.Run`, `TimeProvider`, crypto generator | none | all |
| Reflection, `EqualityComparer<T>.GetHashCode` | none | all |
| `foreach` over a `Dictionary` or `HashSet` field | yes | no |

The list was extended after a first run on these lines, so 52 says what the list covers, not how it does on lines nobody has seen.

## Design

| File | Change |
|---|---|
| `ci/godot/templates/determinism/BannedSymbols.txt` | new: the list, 316 entries (215 .NET, 101 Godot) |
| `ci/godot/tools/New-BannedSymbols.ps1` | new: writes that list from the .NET and Godot assemblies |
| `ci/godot/lib/SimRules.ps1` | new: `Add-SimulationRules` |
| `ci/godot/hyperdot.ps1` | parameter `-Simulation` beside `-McpDiagnostics` (`:273`); a call in `'init'` (`:1058`); the lib in the list (`:366`) |
| `ci/godot/lib/Common.ps1` | `'Simulation'` in `init`'s flags (`:1524`) |
| `ci/godot/lib/Doctor.ps1` | one INFO check beside the coverage-package check (`:1541`) |
| `examples/csharp/src/Example.Core/` | the package, the list and `Determinism/.editorconfig`, as `init` writes them |
| `.agents/skills/determinism/SKILL.md`, `docs/determinism.md`, `docs/reference.md`, `docs/help.md` | how to switch it on, what it cannot see |

### Command line and JSON

```powershell
pwsh ci/godot/hyperdot.ps1 init -Simulation sim                        # a folder of the game
pwsh ci/godot/hyperdot.ps1 init -Simulation ../src/Core/Sim            # one of a library beside it
```

- `-Simulation` takes a comma list of folders, relative to the project. A folder that is not there stops with `invalid-arguments`, which exists.
- What was done goes into `steps[]` through `Write-InitStep` (`ci/godot/lib/Init.ps1:4`), as for every other `init` step. No new result field and no new error code.
- A folder inside the Godot project is also added to `architecture.json`'s `simulation` list if it is not there, so the `foreach` check and GDScript are covered as well.

### What it writes

| File | Content |
|---|---|
| the csproj that builds the folder (the nearest one at or above it) | the package with `PrivateAssets="all"`, `AdditionalFiles`, `GlobalAnalyzerConfigFiles` |
| `BannedSymbols.txt` beside it | the list; without the Godot rows for a library that does not use Godot's SDK |
| `hyperdot.globalconfig` beside it | `dotnet_diagnostic.RS0030.severity = none` |
| `.editorconfig` **inside the folder** | `[*.cs]` and `dotnet_diagnostic.RS0030.severity = error`, appended when the file exists |

Why two settings files: the package reports a warning in the whole project unless told otherwise. The global file switches it off everywhere. A folder's own `.editorconfig` is stronger than a global file, so it switches it on again there and below. The user's own root `.editorconfig` is never touched.

```xml
<ItemGroup>
  <PackageReference Include="Microsoft.CodeAnalysis.BannedApiAnalyzers" Version="5.6.0" PrivateAssets="all" />
  <AdditionalFiles Include="BannedSymbols.txt" />
  <GlobalAnalyzerConfigFiles Include="hyperdot.globalconfig" />
</ItemGroup>
```

The package is a build tool: nothing of it is in the exported game.

### The list

Each row is an id and what to do instead. The compiler prints that text:

```
M:System.MathF.Sin(System.Single);comes from the C library and can differ in the last bit on another system: use integers, a table or fixed-point
```

**A misspelt id is ignored without a word.** So the list is not written by hand. `New-BannedSymbols.ps1` reads the types by reflection, lists every overload, and stops when a type or member it names is gone.

Rotations are not named at all. The script reads the compiled code of the vector, quaternion and matrix types and lists each method, property and constructor that ends in a sine, power or logarithm of `Math` or `MathF`. That finds `new Basis(axis, angle)`, `Transform2D.Rotation` and `Mathf.DbToLinear` without anyone having to think of them, and new ones in a later Godot.

| Group | What is in it |
|---|---|
| Random | `System.Random`, crypto generator, `Guid.NewGuid`, temp file names; Godot's `GD.Rand*`, `Randomize`, `Array.Shuffle`, `Array.PickRandom` |
| Clock | `DateTime`, `DateTimeOffset`, `Stopwatch`, `TimeProvider`, `TickCount`, `Process`; Godot's `Time.*FromSystem`, `GetTicks*` and `SceneTree.CreateTimer` |
| Threads | `Thread`, `ThreadPool`, `Parallel`, `Task.Run`, PLINQ, `ConcurrentBag` |
| Per process | `HashCode`, `GetHashCode` of `object` (every override counts: tuples, records, Godot's vectors), `string`, `StringComparer`, `EqualityComparer<T>`, `RuntimeHelpers` |
| C library maths | sine, power, logarithm and so on in `Math`, `MathF`, `double`, `float`, `Mathf`; `ITrigonometricFunctions<T>` and its like; whatever uses them in the vector, quaternion and matrix types of .NET and Godot |
| Out of sight | `Activator`, `PropertyInfo.GetValue`, `FieldInfo.GetValue`, `MethodBase.Invoke`; `[DllImport]` and `[LibraryImport]` |

Left out on purpose, because they are exact or seeded: `Sqrt`, `Normalized`, `LookingAt`, `GD.RandFromSeed`, and Godot's `RandomNumberGenerator` with a seed. Each message says what to do in any game ("use a seeded one and keep its state in the simulation's state"). It does not name `DeterministicRandom` or `Fnv1a`, which only exist in the example library.

### Function

```powershell
# init -Simulation: the C# files in these folders may use no call that differs between runs or machines.
function Add-SimulationRules([string]$ProjectDir, [string[]]$Folders)
```

For each folder: find the csproj, add the package unless `BannedApiAnalyzers` is already named, write the list unless there is one, write the global file unless there is one, add the severity unless RS0030 is already set. Running it twice changes nothing the second time. A folder that belongs to no csproj gets a `skipped` step and the `architecture.json` entry only.

### Doctor

`Add-Check INFO` when `architecture.json` names a simulation folder that holds C#, or a library beside the game implements `IDeterministic<`, and the csproj does not name `BannedApiAnalyzers`. The remedy is the `init -Simulation` command. INFO only: it never fails.

## Failure cases

| Case | What happens |
|---|---|
| No network on the first build | restore fails as for any package: `build-failed` with NuGet's own text |
| The user already has a `BannedSymbols.txt` | kept; a `skipped` step says so, and the folder uses their list |
| The user already uses the package | their list and their severities stay. `init` writes no list and no global file, only the folder's `.editorconfig`, and says so in a `skipped` step |
| A call is fine (debug drawing, a loading screen) | `#pragma warning disable RS0030 // why` on that line, or move it out of the folder. The skill asks for a reason |
| Generated files | `*.g.cs` files inside the folder are checked too. Godot's own generated code is not in the folder |
| `nameof(DateTime.UtcNow)`, `5.GetHashCode()` | flagged although harmless; use the pragma |
| Windows and Linux | paths are built with .NET's path calls. The csproj keeps its line endings and its byte order mark. Only Linux was run |

**What still gets through**, to be listed in the skill so nobody reads "it builds" as "it is deterministic":

- a helper in another project that calls `Random` or the clock (add the helper to the list), and Godot's own nodes and physics (`RotateY`, `MoveAndSlide`);
- reading a hash table in its own order: `foreach`, `First()`, `Values.Sum()`, `ToList()`;
- `dynamic`, and generic code (`new T()` with `T` = `Random`; the constraint in `where T : ITrigonometricFunctions<T>` is flagged, its caller is not);
- text that depends on the culture. .NET's own CA1304, CA1305 and CA1310 report it;
- a `#pragma` or `[SuppressMessage]`.

`SyncTest` and the seeds in [02](02-planted-bugs-and-sync-seeds.md) are the check for these.

## Tests

- `tests/Test-SimulationRules.ps1` (needs the .NET SDK): a small library with `Sim/` and `Ui/`, the same bad lines in both. After `init -Simulation`: errors in `Sim/` at the expected lines, none in `Ui/`; a second run changes no file; CRLF is kept; an existing `.editorconfig` keeps its text; a missing folder gives `invalid-arguments`.
- The same script holds the list to `prototypes/01-banned-apis/lines/` (52 of 68, and only the `nameof` of the harmless three), and runs `New-BannedSymbols.ps1` against the kit's Godot and compares the result with the committed list, so a new Godot that renames a method is noticed.
- A step in `self-test.yml`'s `init` job; `job-patterns.json`: `"init"` already covers `^ci/godot/`.
- Rows in `docs/self-tests.md` and, through `tests/Get-CoverageMap.ps1`, in `docs/coverage.md`; `AGENTS.md` names the new lib and tool.
- `tests/Test-CommandFlags.ps1` checks that `-Simulation` belongs to `init`.
- The version: `Update-Versions.ps1` reads pins from the examples' csproj files, so `Example.Core.csproj` carries it. It must also rewrite the copy in `SimRules.ps1`.
- `changelog.d/simulation-banned-calls.md`: `Added: ...`.

## Proved so far

Prototype in `prototypes/01-banned-apis/`, Linux, .NET 10, Godot 4.8.

- All 316 ids resolve to a real symbol, checked with Roslyn's own lookup against .NET 10 and Godot 4.8.
- The table above, with the shipped list. `Measure-Lines.ps1` repeats it.
- Folder scoping, in a project with Godot's SDK whose root `.editorconfig` switches all analyzers off: 24 of 24 bad calls in `sim/` and `sim/deep/` stopped the build, among them 13 rotation, angle, easing and decibel calls. `Normalized`, `LookingAt`, a seeded generator and `GetInstanceId` did not. Nothing in `ui/` was reported.
- A csproj with CRLF and a byte order mark keeps both, and a second and third run change nothing. In a project that already has the package with its own list, only the folder's setting is added, and its warnings elsewhere stay.
- `Add-SimulationRules` on a copy of the C# example, for the library beside the game: `Determinism/` is clean. `Net/` gives 7 errors in two files that are not simulation (`DeadReckoning.cs`, `Link.cs`). So name the simulation folder, not everything near it.
- Build time of the example library, three builds each on a busy machine: 3.2 to 4.9 s with it, 3.0 to 3.4 s without.

Not proved: Windows, `doctor`'s check, the `architecture.json` step.

## Work plan

1. **S** `New-BannedSymbols.ps1`, the list, and the test that they agree.
2. **M** `SimRules.ps1`, `-Simulation`, `Test-SimulationRules.ps1`, docs and changelog.
3. **S** The example library uses it; `Update-Versions.ps1` moves the version.
4. **S** `doctor`'s INFO check.

Stop when the package slows the example's build by more than a second on a quiet machine, or when `GlobalAnalyzerConfigFiles` turns out to behave differently in Visual Studio or Rider.

## Open questions for the owner

1. **Error or warning in the folder?** Recommendation: error, for the reasons under Decision.
2. **Should a new C# game from the kit get a `sim/` folder with this on?** Recommendation: no. Most games need no determinism.
