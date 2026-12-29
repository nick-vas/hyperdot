# Line coverage for GDScript, and a trial of 2dog for C# inside Godot

`test -Coverage` reports which lines the tests ran, but only for C#. In a GDScript game it reports nothing, and `-MinCoverage` stops with `no-coverage`. With this change the GUT tests of a GDScript game give a coverage report too, in the same place and the same format. A game with both languages gets one report. The second part, 2dog, would let C# tests that need Godot count towards coverage without starting the game. It works in our trial, but we do not put it into the kit yet.

## Decision

| Part | What | Default |
|---|---|---|
| A. GDScript coverage | **Our own**, about 100 lines of PowerShell and one small GDScript | on whenever `-Coverage` or `-MinCoverage` is given and the GUT tests pass |
| B. 2dog | **Trial, documentation only** | - |

**Why not depend on godot-code-coverage** (MIT)? It proves the idea, and we take the idea from it: put a mark in front of each statement and see which marks were reached. But:

- it does not run on Godot 4.8 without a fix (the return type of `get_coverage_collector`, `coverage.gd:493`), and its last commit is from December 2025;
- it changes scripts in memory while the game runs, and reloads them. It does not put them back at the end, since that "can cause scripts to crash" (its own comment). It must be called from a GUT hook script, which a game may already use for something else;
- it writes its own text and JSON, no Cobertura, and leaves out scripts that were never loaded unless told which folders to add.

Hyperdot already makes throwaway copies of a game for `-PlantBugs`. In a copy the marks can simply be written into the files. That needs no reload and no hook, and no add-on in the user's project.

**Not done:** branch coverage, coverage of `smoke`, `flows` or `playthrough`, GDScript tests under gdUnit4 (the kit does not run those).

## Today

- `ci/godot/hyperdot.ps1:611` passes `-Coverage` to every runner except a list that starts with `'gut'`.
- `Merge-Coverage` (`ci/godot/lib/Report.ps1:395`) picks up every `*.cobertura.xml` under the results folder and merges them with reportgenerator. **A GDScript report only has to be written there.**
- The GUT run: `ci/godot/lib/Runners.ps1:398`, with `Get-GutArguments` (`:245`).
- Copies: `Get-CopyFiles` and `Copy-PlantFile` (`ci/godot/lib/PlantedBugs.ps1:228`, `:268`). What is game code and what is a test: `Test-PlantableFile` (`:17`).
- C# tests marked `[RequireGodotRuntime]` run in another process and are missing from the report (`.agents/skills/godot-pitfalls/SKILL.md:13`). GoDotTest is the answer today.

## Design

### A. GDScript coverage

| File | Change |
|---|---|
| `ci/godot/lib/GdStatements.ps1` | new: `Get-GdStatements`, the same file as in [02](02-planted-bugs-and-sync-seeds.md) (`prototypes/02-planter/GdStatements.ps1`). Whichever design comes first adds it |
| `ci/godot/lib/GdCoverage.ps1` | new: the marks, the run, the Cobertura file |
| `ci/godot/tools/cover.gd` | new: the collector, copied into the copy. Valid GDScript as it lies there (`n.resize(1)`; the number is written in when it is copied), because `tests/Test-StrictWarnings.ps1` compiles every script in that folder with all warnings as errors |
| `ci/godot/hyperdot.ps1` | both libs in the list (`:366`); a call before `Merge-Coverage` (`:615`) |
| `ci/godot/lib/PlantedBugs.ps1` | the string fix (part D of [02](02-planted-bugs-and-sync-seeds.md)), without which some scripts break |

```powershell
function Get-GdStatements([string]$Text)                                             # GdStatements.ps1: Line, Column of every statement in a function body
function Add-GdMarks([string]$Text, [object[]]$Statements, [int]$FirstMark)          # the text with a mark in front of each
function Write-GdCobertura([object[]]$Files, [byte[]]$Marks, [string]$Path)
function Invoke-GutCoverage([string]$Project, [string]$ResultsDir, [string]$Filter, [int]$Expected)
```

**A mark stays on the statement's own line**, so every line number in the copy is that of the original:

```gdscript
	preload("res://hyperdot_cover.gd").n[41] = 1; if combo > 5:
		preload("res://hyperdot_cover.gd").n[42] = 1; return combo
```

`n` is one static `PackedByteArray` for the whole game, one byte a statement. The collector is an autoload in the copy's `project.godot`. When the game ends it writes the array to the file named in `HYPERDOT_COVER`.

Steps of `Invoke-GutCoverage`:

1. Copy the game to a temp folder.
2. Mark every `.gd` that is not a test or an add-on. Scripts no test loads are marked too, so they count as 0%.
3. Run GUT once more, on the copy. The tests' verdict is always that of the normal run, never of this one.
4. Check that the marks file exists and that as many tests ran as before.
5. Write `<results>/gut/coverage/gut.cobertura.xml` with the paths of the real files. Delete the copy. A class is named after its script with dots for slashes (`playtest.playtest_tracker.gd`): reportgenerator keeps only what stands before a slash, and would show one row for a whole folder.

What counts as a statement:

| | |
|---|---|
| Counted | statements in functions, in `set` and `get`, in a lambda assigned to a variable; the body of a one-line function |
| Not counted | `else:` and `elif` (nothing can stand before them), patterns of `match`, declarations outside functions, the inside of a statement over several lines. **That includes a lambda written as an argument**, as in `button.pressed.connect(func(): ...)`: the call counts as one line, reached when it connects, whatever happens inside |

Easy to get wrong: a `match` block's direct lines are patterns, but the blocks below them are code. `{"a": var q} when q > 3:` is a pattern. A plain `"` string may run over several lines.

**JSON:** nothing new. `coverage.linePercent` is filled where it was `null`. A marked copy that does not run gives `coverage.error` and `coverage-tool-failed`, through `Invoke-CoverageStep` (`Report.ps1:850`). `no-coverage` no longer comes up for a GDScript game with tests. `tests/Test-ErrorCodes.ps1:149` expects it from exactly such a game, so that check moves to `-Runners smoke`, which collects none.

**One change people will notice:** a game with C# and GUT tests gets its GDScript lines added to the total. An existing `-MinCoverage` may then fail. The changelog entry is `Changed:` and says so.

### B. 2dog: what a user would do

2dog (MIT, 4.8.0.253) runs Godot as a library inside the test process. A separate test project next to the game holds the tests. The parts that took us time:

- Put it in `game/host/` with a `.gdignore`, and add `<Compile Remove="host/**" />` to the game's csproj.
- Use `xunit.v3` with `xunit.runner.visualstudio`, `Microsoft.NET.Test.Sdk` and `coverlet.collector`, **not** its Microsoft.Testing.Platform host. On .NET 10, plain `dotnet test` refuses that one, and it tries to send usage data to Microsoft unless `TESTINGPLATFORM_TELEMETRY_OPTOUT=1` is set.
- Build with `-p:IncludeTests=false`, so the game's own tests stay out.

The `dotnet` runner then needs no change: it is an ordinary test project that writes Cobertura.

We write this into `docs/research.md` and one line into `godot-pitfalls` ("or 2dog, on trial"). No package in the examples, no `init` step.

Why not more: GoDotTest already covers code inside Godot. 2dog is a build of the engine by a third party that must match each Godot release exactly. A crash of the engine takes all test results with it. It is worth it when a game has many C# scene tests: starting the engine once saved most of the time.

## Failure cases

| Case | What happens |
|---|---|
| A marked script does not compile (a form we do not know) | fewer tests run than before, or none: `coverage-tool-failed` with both numbers and the log `gut/gut-coverage.log`. Results of the tests are kept |
| A test crashes or hangs only on the copy | the usual process limit ends it; no marks file; same error |
| A test that depends on files git ignores | the copy takes the whole project folder, without build output |
| A test that depends on its place on disk (the kit's template two folders up) | skips or fails on the copy. Skipped tests still count, so the check passes. A failing one does not matter as long as it ran |
| Tests that measure time | the marks slow the game down a little (copying, marking and the second run together took at most 5% longer than the first run in two games); their verdict there is ignored |
| Flaky number of tests | the check reports it. Rare, as GUT collects tests from files |
| No .NET SDK on the machine of a GDScript game | reportgenerator is a .NET tool, so no report: `coverage-tool-failed`. `docs/reference.md` has to say so |
| Threads | marks only ever write 1, so two threads cannot disturb each other |
| Windows | nothing in it depends on the system. Not run there |
| A line is not worth testing | no switch for a single line. Leave it uncovered; `-MinCoverage` is a percentage |

Cost: the GUT tests run twice when coverage is asked for. This is why it stays behind `-Coverage`.

## Tests

- `tests/Test-GdCoverage.ps1`:
  - without Godot: `Get-GdStatements` on `edge.gd` (in `prototypes/03-gdscript-coverage/`) gives exactly the expected lines, with LF and CRLF; `Add-GdMarks` changes no line count.
  - with Godot: a small game with one untested function and one script never loaded. `coverage.linePercent` is the number counted by hand; `-MinCoverage` above it gives `coverage-below-minimum`; the game's files are unchanged; the copy is gone.
  - a marked copy that is made to fail gives `coverage-tool-failed` and keeps `runnerResults`.
  - the report has one row per script, also for two scripts in one folder.
- `tests/Test-ErrorCodes.ps1:149` changes as above. `tests/Test-StrictWarnings.ps1` and `tests/Test-PowerShellPatterns.ps1` cover the new tool and libs without a change.
- A step beside `Test-CoverageTool.ps1` in `self-test.yml` for the part without Godot, and one in a job that sets Godot up; `ci/godot/` changes already start those jobs.
- Rows in `docs/self-tests.md`; `docs/coverage.md` from its script; `AGENTS.md` names the libs and the tool.
- Text to change: `docs/reference.md:33`, the comment at `-Coverage` in `hyperdot.ps1:89`, `godot-test-loop` (`:85`, `:112`), `docs/json.md` (`coverage`).
- `changelog.d/gdscript-coverage.md`: `Changed: test -Coverage also covers GDScript run by GUT ...`.

## Proved so far

**A.** Prototype wired into a copy of the kit (`prototypes/03-gdscript-coverage/`), Linux, Godot 4.8 standard.

| Game | Tests | Lines reached | GUT alone | Added by coverage (copy, marks, second run) |
|---|---|---|---|---|
| GDScript example | 13 | 122 of 129 (94.5%) | 1.2 s | 1.4 s |
| `cards` (benchmark) | 55 | 548 of 806 (67.9%) | 6.1 s | 6.4 s |
| `racing` (benchmark) | 69 | 639 of 909 (70.2%) | 19.7 s | 20.6 s |

Middle of three runs, without the time reportgenerator takes.

- `tests/Test-StrictWarnings.ps1` and `tests/Test-PowerShellPatterns.ps1` pass with the prototype in place. `tests/Test-ErrorCodes.ps1`, run once with each build of Godot, passed every check in at least one run, `no-coverage` in both. The one failure per run (a C# game on the standard build, a web export on the .NET build) also happens in the unchanged kit on that machine.
- A test that crashes only on the marked copy gives `coverage-tool-failed`; the results of the normal run are kept.
- `test -Coverage -Json` returned `linePercent: 94.5`; `-MinCoverage 90` on `cards` ended with `coverage-below-minimum` at 67.9%.
- It finds what planted bugs find: line 264 of `playtest_tracker.gd` is one of the 7 lines not reached. It does **not** find line 188, which is reached but never checked. Coverage and planted bugs answer different questions.
- **Marking keeps scripts valid.** We marked every script of eight published projects (GUT, GECS, Pandora, ProtonScatter, YARD, the road generator, Godot's benchmarks and gloot) and loaded them before and after. In seven of them, 121,163 statements in 2,184 files (add-ons they carry included), no script that loaded before stopped loading. In three of them 189 scripts do not load even unmarked, so for those it shows nothing; the list stayed the same. The first try broke one, by a string over two lines; that led to the fix in [02](02-planted-bugs-and-sync-seeds.md). gloot did not finish loading even unmarked, so it says nothing.
- A game script with threads, `match` with guards, lambdas, inner classes, CRLF and a path with a space passed.

Not proved: Windows, a C# game with GUT tests, very large games.

**B.** On the C# example, Linux, headless:

| | |
|---|---|
| Coverage | works: Cobertura with game code from one `dotnet test`; 34.5% of `Example` from one test of 120 frames |
| Many scenes in one engine | 320 scenes in one test, about 10 s, no growing node or object count |
| Start and stop | 20 of 20 cycles; two at once pass |
| Failures | a thrown error, a failed check, `GD.PushError`, a missing resource and an error in a deferred call each fail their own test, and the next test still passes |
| Left behind nodes | **not** reported |
| Engine crash | ends the whole run without a summary |
| Time | engine start and one small test 1.2 to 2.4 s; the kit's gdUnit4 run of two scene tests 16 s |

Not tested: Windows, macOS, rendering, a test that hangs.

## Work plan

1. **S** From [02](02-planted-bugs-and-sync-seeds.md): the string fix and `GdStatements.ps1`, with its test here if 02 A has not come first.
2. **M** Marks, collector, Cobertura, the call in `hyperdot.ps1`, the test with Godot.
3. **S** Docs, skills, changelog.
4. **S** The 2dog note.

Stop A when marking breaks scripts of a real game in a way that a fix in `Get-GdStatements` cannot solve in general. Take B up again when a user asks for coverage of C# scene tests and GoDotTest does not suit them, and 2dog has followed two Godot releases in time.

## Open questions for the owner

1. **Should GDScript lines count in the total of a mixed game from the first release?** Recommendation: yes, with the changelog note. A total that leaves out half the game misleads.
2. **Is the second GUT run acceptable?** Recommendation: yes. Judging tests on changed code would be faster, but a failure there would be hard to explain.
