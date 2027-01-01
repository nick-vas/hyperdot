---
name: godot-test-loop
description: Use when adding, changing or fixing behaviour in a Godot 4.x project before writing implementation code, when deciding what a change needs tested, or when choosing, setting up or pinning the versions of its test frameworks.
---

# Test-first loop for Godot

Run everything through `hyperdot.ps1` (PowerShell 7). It detects the project, installs the right Godot, builds,
and runs every test framework the project uses. Always pass `-Json -Quiet`: stdout is one parseable document and Godot's
own output goes to a log file instead of your context. Where the path below is not filled in, AGENTS.md has it.

```powershell
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 test -Json -Quiet   # failures come with file, line and message; the full log is the file "log" names
```

## What to test

The loop below is for behaviour. What a change needs depends on what it is and on the plan's phase (the phase `/game`
reports, or `plan -Json` `currentPhase.id`). Stage 0-1 is concept, prototype, jam-concept and jam-loop; stage 2 on is the
rest. A game without a plan, or with a phase not in `workflow.json`'s `stages`, follows the stage 2 column.

| Change | Stage 0-1 | Stage 2 on |
|---|---|---|
| **Behaviour** (a mechanic, AI, saves, the economy) | Tests for pure logic and rules that will not change (damage rules, a save that loads back, no duplicated items, no soft-lock); the rest rides on `validate`, `smoke` and `flows` | The loop below |
| **Tuning** (speeds, timings, windows) | No test; an exported value the user tunes in the editor (`game-design`) | No test that copies the number; a balance rule the design fixes on purpose is tested, reading the value from the code |
| **Content** (levels, props, layout) | No test per level; `test -Runners content` (with `placement.json`, every level's placed objects are checked) | The same, plus `playthrough` once a bot exists (`playthrough.json`) |
| **Looks** (palette, lighting, UI style) | `art` (with `art.json`) | `art`, and screenshot baselines (`shot -Baseline`) once the look is settled |

- A test reads a tuned value from the gameplay code (`Player.JumpVelocity`, `player.gd`'s const), as
  `placement_check.gd` reads its limits; it never writes the number again. A test that breaks on every tuning pass
  checks nothing.
- When the prototype's verdict is PROCEED, the mechanics that stayed get their tests first, in the vertical slice.
- `test -Runners content` runs every check but the game's own tests. The Stop hook accepts it when only `.tscn` and
  `.tres` files changed and none embeds a script, has a resource with a script, is an autoload, or changes a signal
  connection, a node's script or a method track; otherwise it asks for the full run. A look that touches a shader, a
  `.json` palette or a script, or a new level with a root script, needs the full run.
- A fixed bug gets its regression test at every stage. A level bug gets it in the check that covers every level
  (`placement.json`, `playthrough`), not in a test for that one level.
- A looser rule decides what gets written, never what may fail.

## The loop

1. **Orient.** `detect -Json` (what exists) then `doctor -Json` (what is misconfigured). Fix every `FAIL`
   before writing code. See `godot-diagnose`.
2. **Write the failing test first** (for behaviour; What to test, above). Pick the framework by what is under test (Choosing a framework, below):
   engine-free logic -> plain xUnit/GUT; nodes and scenes -> gdUnit4Net `[RequireGodotRuntime]` or GUT.
3. **Run only that test and watch it fail for the right reason.**
   `test -Json -Runners dotnet -Filter 'FullyQualifiedName~Combo'` /
   `-Runners gut -Filter test_combo` / `-Runners godottest -Filter PlayerTest`.
   A pass before you wrote the code means the test checks nothing.
4. **Make it pass with the smallest change.**
5. **Run the whole suite.** `test -Json` with no filter. `validate`, `flows` and `smoke` run too: they catch broken
   scene references, broken UI flows and runtime errors that no unit test covers (`ui-flows`).
6. **Refactor with the kit green**, then repeat. Before saying it is done, follow `verify-before-done`.

### When the loop does not converge

Fix, run, repeat has to end. Count attempts at one failure, not runs: an attempt is one change to the code followed by a
run of the same scope. The same failure is the same `error.code` with the same `engineErrors[].key`, or the same test
name still in `failureDelta.stillFailing`. For a test, the kit counts for you: `stillFailing[].streak` is the number of
runs of this scope in a row that had it (`failureDelta.longestStreak` is the largest), so a streak of 3 is the third
attempt; keep your own count for a failure that is not a test (`build-failed`, `import-failed`).

- **After 3 attempts at the same failure, stop changing code.** Write down in a line each what you tried and what the run
  showed. Then read the log the `log` field names once, start from the first error in it rather than the last, and
  check the cause you assumed against the file and line the JSON gave.
- **A fourth attempt needs a different cause.** A new idea that explains every attempt so far, tried once; never the same
  change again with a small variation.
- **Still failing after that, report and ask.** Say which failure, what each attempt changed and what each run showed, and
  that you stopped. Do not skip, loosen or quarantine the test (see Rules), and do not report a partly fixed run as green.
- **A change that adds `failureDelta.new` is going backwards.** Undo it, then count it as an attempt.
- **A run that fails for a reason outside the code** (`download-failed`, `unsafe-results-dir`) is not an attempt: fix the
  cause or report it.

## Choosing a framework

| Situation | Use | Why |
|---|---|---|
| GDScript project | **GUT** | Largest GDScript community; the kit installs the right release for your Godot |
| C# logic with no engine types | **xUnit/NUnit/MSTest** (`dotnet` runner) | Fastest, no Godot start-up, coverlet coverage works |
| C# code that needs nodes/scenes | **gdUnit4Net** `[TestSuite]` + `[RequireGodotRuntime]` | `dotnet test` + IDE test explorer; scene runner, mocking |
| C# code that only runs in the live game; coverage of engine-only code | **GoDotTest** | Tests run inside the real game process; coverage via coverlet console |
| Any project, zero tests to write | `smoke` + `validate` (always on) | Loads everything, plays the main scene, fails on any error |

Mix them: a class library with xUnit for pure logic, gdUnit4Net for scenes, GoDotTest if you need in-game coverage.
Keep engine-free logic in plain classes so most tests need no Godot at all.

### Versions verified on Godot 4.8.0 / .NET 10

```xml
<Project Sdk="Godot.NET.Sdk/4.8.0">
<PackageReference Include="Microsoft.NET.Test.Sdk" Version="18.11.0" />
<PackageReference Include="gdUnit4.api" Version="5.0.0" />
<PackageReference Include="gdUnit4.test.adapter" Version="3.0.0" />   <!-- 3.1.x needs a pre-release api -->
<PackageReference Include="Chickensoft.GoDotTest" Version="2.0.49" />
<PackageReference Include="coverlet.collector" Version="10.1.0" />
```
GUT: v9.7.1 for Godot 4.8 (v9.7.1 for 4.7, v9.6.1 for 4.6, v9.5.0 for 4.5, v9.4.0 for 4.4). GUT releases are tied to one Godot
minor; the kit installs the matching one and keeps it in step when you upgrade Godot. No GUT release for Godot 4.8 yet:
the kit installs the 4.7 one, which passes its GUT suites on 4.8 (stand-in). An `addons/gut` you
committed yourself (no `.hyperdot-version` file) is never touched.

### Setup notes

- **gdUnit4Net**: the kit writes the `.runsettings` (`GODOT_BIN`, `--headless`). Tests without
  `[RequireGodotRuntime]` run as plain .NET; with it they run inside Godot. Add `gdunit4_testadapter*/` to `.gitignore`.
- **GoDotTest**: needs a small scene whose script calls `GoTest.RunTests(...)`; the kit finds it and runs
  `--run-tests --quit-on-finish`.
- **GUT**: `test_*.gd` extending `GutTest`; a `.gutconfig.json` overrides folders and prefix.
- Run `hyperdot.ps1 init` to add a starter test with release-safe packaging.
- Coverage: GDScript counts under GUT (the tests run once more on a marked copy). C# tests inside the engine (`[RequireGodotRuntime]`) are invisible to coverlet's `dotnet` collector. Use
  GoDotTest for in-engine coverage, or accept dotnet-side coverage as a floor on the pure logic.

## Reading the result

`ok` is the verdict. When `ok` is false, `error.code` says why and the detail is in the matching field:

| `error.code` | Look at | Typical fix |
|---|---|---|
| `build-failed` | `diagnostics[]` (`file`, `line`, `column`, `code`, `message`) | fix the C# error at that line |
| `import-failed` / `engine-errors` | `engineErrors[]` (`message`, `file`, `line`) | fix the script/scene Godot named |
| `tests-failed` | `runnerResults[].failures[]` (`name`, `message`, `file`, `line`) | fix the code under test, or the test |
| `coverage-below-minimum` / `no-coverage` | `coverage` | add tests; for gdUnit4Net see `godot-pitfalls` |
| `coverage-tool-failed` | `coverage.error`, `log` | the tests passed: fix the .NET or network problem it names, not the game |
| `unsafe-results-dir` | - | pass a dedicated `-Results` folder |
| `results-busy` | - | another run is using the folder: wait for it, or pass another `-Results`; runs started in parallel need one each |
| `download-failed` | `error.message` (the URL) | the network or the server, not your code: retry later; never change the game for it |
| `unknown-godot-version` | `error.message` (the URL) | no Godot of that version exists: correct `-GodotVersion` or the version the project names |
| `unexpected-error` | `error.message` | usually a bad path or argument |

With `tests-failed`, read `failureDelta.new` first: those failures were not there in the last run with the same
runners and `-Filter`, so your change (or the test you just wrote) caused them; deal with them before anything else.
`stillFailing` were failing before (report them, do not hide them), `fixed` is what your change repaired, and each
`failures[]` item says the same in its `new` field. `comparedWith: null` means no earlier run had that scope, so nothing
is known to be new: run the full suite once before changing code, and it becomes the baseline for the next full run.

`ok: true` can still carry `flaky[]` (with `-Retry`, tests that failed and then passed on a retry) and `quarantined[]`
(failing tests the project's `quarantine.json` excuses until a date). Neither is a clean pass: name them in your report.
A flaky test may hide a real bug (timing, state left by another test); `status -Json` lists repeat offenders in `flakyTests`.

Full contract: `docs/json.md`. Logs are on stderr; never parse them when the JSON has the answer.

## Rules

- A run with zero tests fails on purpose. Do not "fix" that by lowering expectations; wire the framework.
- Godot exits 0 after printing `ERROR:`. The kit scans for it; `HYPERDOT_IGNORE_ERRORS` (a regex) is for
  a known engine message only, never for your own errors, except one a C# test causes on purpose (keep the regex narrow: it
  holds for every command).
- Never skip, delete or loosen a test to get green. Fix the code or ask.
- New bug -> first a regression test that fails, then the fix.
- Objects placed in levels (AI points, interactables, zip lines, landmarks) are checked in every run, not by hand:
  `game-data` section 6.
- Let the code's own checks do the testing (Kevin Dill, Kythera AI, GDC): validators and `push_error`/`push_warning` in
  the game catch what tests at the interface cannot see. An unexpected one fails the test (GUT 9.7.1 fails on
  `push_error` by default; the kit fails on `ERROR:`); an expected one is counted exactly: feed a bad data file and
  `assert_push_error_count(3)` or `assert_push_warning_count(3)` (GUT), or have a C# validator return its problems
  and assert their number. Debug-only validators that run on every level load make every test that loads a level a
  data check.
- A stress test for code that steps with `delta`: a big level, many agents, a thousand updates with `delta` growing
  each step from tiny to huge (say 1/240 s to 0.25 s), a save and reload every 200 updates, nothing may break. Dill's
  found bugs that appear only at bad frame rates.
- Slow tests (stress, long replays) get a category, `[Trait("Category", "Slow")]`; the inner loop leaves them out with
  `test -Runners dotnet -Filter 'Category!=Slow'` (a dotnet test filter: the other runners would take it for a test
  name, find none and fail the run), and CI runs everything.
- A test that passes and fails on the same code usually waits a fixed time (a boot that grows with content), depends on
  state an earlier test left, or calls an outside service (Jafar Soltani, Rare, on Sea of Thieves, GDC 2018). Wait on a
  condition with a time-out, set up its own state, fake the service.
- Wait for a result by polling a condition with a generous time-out, never a fixed number of frames or seconds: a fixed
  wait breaks when work moves a frame and wastes time on every run. GUT: `assert_true(await wait_until(func(): return door.is_open, 5))`.
- gdUnit4 tests that wait for physics ticks (`await ToSignal(tree, SceneTree.SignalName.PhysicsFrame)`, `SimulateFrames`)
  run on the wall clock, 1/60 s a tick. `test -FixedFps 60` (the game's tick rate) runs them as fast as the CPU allows,
  with the same tick length (`test` suggests it, `fixedFpsHint`, when it would save time). Do not use it when a test depends on audio, the network or .NET timers, which still follow the wall clock.
  It reaches only `smoke` and the gdUnit4 tests, not GUT or GoDotTest, and with `-Coverage` it gains little (on the C# example
  2 s of 89: coverage makes the plain .NET tests the slowest part).
- To see whether new tests would notice a bug, `test -PlantBugs 10` after they pass: it plants bugs in the lines you changed, in a
  copy, and lists the ones nothing noticed (`plantedBugs.missed[]`). Write a test for each that matters, not for those that
  change nothing the player gets. `reason` set means nothing was checked. A C# bug takes 10 to 30 s, a GDScript one 1 to 3 s.
- Never add a test to `quarantine.json` to get green on your own: it needs the user's agreement, an owner and an end date.
