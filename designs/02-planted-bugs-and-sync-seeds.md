# Bigger planted bugs, planted faster; and more ways to catch a desync

Two changes to how Hyperdot checks that tests are worth something.

**Planted bugs.** `test -PlantBugs` swaps one operator or number at a time and lists the bugs no test noticed. It cannot show a line that no test needs at all. With this change it also takes out whole statements and swaps `true` and `false`, and it works on several copies of the game at once, so more bugs fit in the same time.

**Desyncs.** The C# example's `SyncTest` runs one recorded match. With this change it runs a hundred, a second test covers what `SyncTest` cannot see by design, and a failing run of a minute is cut down, for most faults to a few dozen frames.

## Decision

| Part | What | Default |
|---|---|---|
| A. Delete a statement, `true`/`false` | The idea from gdmutant (MIT), written anew in `PlantedBugs.ps1` | on, within the number given to `-PlantBugs` |
| B. Several copies at once | ours | on: half the processor's cores, at most 4 |
| C. Four missing tests, two in each example | tests | - |
| D. A string over several lines hides its text from the planter | fix | - |
| E. `RollbackTest`, `Reduce` and 100 seeds in `Example.Core` | code in the example that games copy | - |

- **Not done:** depending on gdmutant. It needs Python (which `AGENTS.md` rules out for tooling), and 0.1.13 can leave a bug in the user's own file (see Failure cases). Hyperdot's planter only ever changes a copy.
- **Not done:** CsCheck as a package. Our own reducer needs none. Its results are longer (for the rare counter 63 frames in the middle, against 20 to 22 with CsCheck and a generator that holds buttons), but short enough to work with. The skill names CsCheck as an option.
- **Not done:** new kinds in the benchmark, whose results depend on what is planted. It calls `Get-CodeSwaps`, which gets no new kinds. Part D changes what that returns for a string over several lines; in the 2,103 `.gd` and `.cs` files of `benchmark/`, `examples/` and the templates no count changed.

## Today

- `Get-CodeSwaps` (`ci/godot/lib/PlantedBugs.ps1:68`) finds the places. It is shared with the benchmark (`benchmark/GameProgramme.ps1:11`, `benchmark/FieldTest.ps1:67`).
- `Invoke-PlantedBugs` (`:348`) copies the game once, runs the tests on the unchanged copy for a baseline, then plants one bug after another. Each run may take 3 times the baseline, at least 10 s. `Invoke-PlantRun` (`:302`) gives a run its own home, `user://` and temp folder, so runs do not meet except in the copy.
- `Hide-CodeLiterals` (`:23`) blanks strings and comments. It carries `"""` strings over to the next line, but not a plain `"` string, which GDScript also allows over several lines. Bugs are then planted **inside the text** (shown with a four-line example), and count as missed.
- `DeterminismCheck.SyncTest` (`examples/csharp/src/Example.Core/Determinism/Replay.cs:56`) is run with one seed and depths 1 and 7 (`RollbackTests.cs:271`).

## Design

### A. Bigger bugs

| File | Change |
|---|---|
| `ci/godot/lib/GdStatements.ps1` | new: `Get-GdStatements`, where each GDScript statement starts. The file ships in `prototypes/02-planter/`; [03](03-gdscript-coverage-and-2dog.md) uses the same one |
| `ci/godot/lib/PlantedBugs.ps1` | `Get-CodeDrops`; `Invoke-PlantedBugs` adds its places to those of `Get-CodeSwaps` (`:393`) |
| `ci/godot/hyperdot.ps1:366` | the new lib in the list |

```powershell
# Same objects as Get-CodeSwaps: Line, Column, From, To, Before, After.
function Get-CodeDrops([string]$Text, [bool]$CSharp)
```

- A GDScript statement becomes `pass`, a C# one `;`. `Set-CodeSwap` and `Get-SwapOrder` need no change.
- **Left out**, because the result would not compile or would say nothing: declarations, `return` with a value, `break` (mostly an endless loop), headers that open a block, statements that go on over more lines (a string that does included), a one-line `if` with an `elif` or `else` below it, and log calls (`print`, `push_error`, `GD.Print`, `assert`).
- C# has no parser here. A line counts only when it is one whole call, assignment, `++`, `return;` or `continue;`, and the line before it ended a statement.
- `true` and `false` are swapped in code only, not in a C# `const` or an attribute.

**JSON does not change.** An entry of `missed[]` has `from` with the statement and `to` with `pass` or `;`:

```json
{ "file": "playtest/playtest_tracker.gd", "line": 188, "from": "_close_solved(now)", "to": "pass", "code": "_close_solved(now)" }
```

`docs/json.md:1099` promises the same bugs again for the same code. That still holds, but the choice differs from the version before. The changelog says so.

### B. Several copies at once

The loop over the chosen bugs (`Invoke-PlantedBugs`) becomes a queue with workers.

```powershell
function Invoke-PlantQueue($One, [string[]]$Files, $Queue, [int]$Jobs)            # starts the workers; what they leave is done in the first copy
function New-PlantWorker([int]$Number, $One, [string[]]$Files, $Queue, $Together)  # its own copy and its own baseline, then the queue
function Invoke-PlantWorker($One, $Queue)                                          # one copy: plant, run, judge, restore, next
```

```powershell
$answers = @(1..$Jobs | ForEach-Object -ThrottleLimit $Jobs -Parallel {
    Set-StrictMode -Version 3.0; $ErrorActionPreference = 'Stop'      # neither comes over from the caller
    $number = $_
    try {
        foreach ($lib in $using:libs) { . $lib }                      # a runspace starts empty: $script: state is its own
        New-PlantWorker $number $using:One $using:Files $using:Queue $using:together
    } catch { [pscustomobject]@{ At = -1; Swap = $null; Verdict = "copy $number of $($using:Jobs) dropped out: $($_.Exception.Message)" } }
})
```

Easy to get wrong:

- **A failure must end one worker, not the run.** An error that leaves the parallel block reaches the caller and stops everything, and inside the block strict mode is off and errors do not stop. So the block sets both and catches. A worker that fails puts the bug it holds back into the queue and says why in the log. The others take its share. What no worker judged is planted in the first copy, one after another, as today.
- **The time limit.** Tests run slower when several games share the machine. Each worker therefore measures the unchanged tests itself, while the others do the same (`$Together`, a barrier). A limit from a quiet run would report false `timedOut`.
- **A worker whose unchanged copy fails drops out** (a run that does not start, or a failing test). Two copies can collide over a fixed network port. The barrier makes that show at once, before any bug is judged, but a short use of a port may still slip through and make a bug look noticed. For such a game `HYPERDOT_PLANT_JOBS=1` turns the copies off. It is an environment variable, not a parameter, and the self-test uses it too.
- Workers = `[Math]::Clamp([Environment]::ProcessorCount / 2, 1, 4)`, never more than there are bugs.
- The report is sorted by the bugs' own order, so it does not depend on who was first.
- **What the workers share is a hashtable they only read.** With a `[pscustomobject]` one run failed at random (`PSObject` is not safe to use from several runspaces). Each worker makes its own copy of the fields.
- `$script:LastLoggedRun` and `$script:QuietMode` are per runspace, which is what is wanted. On Windows the job object that ends child programs is locked (`ci/godot/tools/KitJob.cs:82`).

### C. Four untested lines

Found by deleting statements in the GDScript playtest tracker, then checking the same behaviour in C#. All tests of the example pass without any one of these lines (13 in GDScript, 615 in `Example.Core.Tests`):

| Line | Without it | New test |
|---|---|---|
| `playtest_tracker.gd:188` `_close_solved(now)` | a level that ends while the player stands by a solved puzzle loses the `solved_but_stayed` event | `test_playtest_tracker.gd`: end the level 35 s after solving; expect that event, then `level_time` |
| `playtest_tracker.gd:264` `_queue.pop_front()` | the queue grows without end | the same file: send `MAX_QUEUE + 5` events; expect `MAX_QUEUE`, the first with `seq` 6 |
| `Telemetry/Playtest.cs:209` `CloseSolved(now)` | as line 188 | `PlaytestTests.cs`: as for line 188 |
| `Telemetry/Telemetry.cs:164` `_queue.RemoveAt(0)` | as line 264 | `TelemetryTests.cs`: 15 events into a queue of 10; expect `seq` 6 to 15 |

All four are written (`prototypes/02-planter/example-tests.patch`). Each passes, and fails when its line is taken out.

### D. Strings over several lines

`Hide-CodeLiterals` keeps the open quote in `$State['Open']` for GDScript. Callers that make their own state get the key. C# ends such a string at the line's end, as before.

### E. Desyncs

`examples/csharp/src/Example.Core/Determinism/Replay.cs`, in `DeterminismCheck`:

```csharp
// Again and again it plays 1 to depth ticks with wrong inputs, loads, plays the real ones,
// and compares each checksum with a simulation that never guessed.
public static Divergence? RollbackTest<TState, TInput>(
    Func<IDeterministic<TState, TInput>> create, IReadOnlyList<TInput> inputs, int depth = 7);

// Takes out halves, quarters, ... single ticks while it still fails: a short failing list, not the shortest.
public static IReadOnlyList<TInput> Reduce<TInput>(
    IReadOnlyList<TInput> inputs, Func<IReadOnlyList<TInput>, bool> fails);
```

**Why a second test.** `SyncTest` steps the *same* inputs again. A table filled during a wrong guess and kept across `Load` therefore looks right to it, at any number of seeds. In a real rollback the inputs change, and the game desyncs. That is a likely bug: a cache of path or hit results by frame number.

Two details matter, both found by getting them wrong first:

- The wrong inputs come from another part of the same recording (`inputs[(k + inputs.Count / 2 + 1) % inputs.Count]`). Holding the last input, as netcode does, hides a bug that remembers the previous button.
- The length of a guess goes 1, 2, ... `depth`. With a fixed 7, a cache of only the last frame was never caught.

**A bug that does not repeat.** A desync from the clock or a global generator fails now and then, and a cut-down input may pass next time. After reducing, the test (`FindDesync` in `RollbackTests.cs`) runs the result 5 times. If it does not fail every time, the message says so and names the clock and unseeded generators, because that is itself the answer.

Tests in `RollbackTests.cs`: 100 seeds of `Inputs(3600, seed)`, depth 7, through both checks. A failure prints the seed, the tick and the reduced inputs as C# that can be pasted into a new test.

## Failure cases

| Case | What happens |
|---|---|
| A deletion changes nothing (`file.close()` before the function ends) | listed as missed. As today it is a warning and never fails the run; the text in `docs/json.md` covers it |
| A deletion makes an endless loop | the worker's time limit ends it, `timedOut[]` |
| A deletion does not compile | `broken[]`. Costs one run, in C# one build |
| Tests with a fixed port or shared file | copies that collide drop out, see B |
| Ctrl-C or a kill | the copies stay in the temp folder at worst; the game is untouched. Not tested with workers |
| Little disk space | every worker needs a copy of the game. A copy that cannot be made, or breaks later, ends that worker only; its bug goes back into the queue |
| Windows | file locks after a killed Godot may delay the restore. Not run |

For comparison, gdmutant 0.1.13 with `--jobs 1` changes the user's file in place. Ended with SIGTERM or SIGKILL it left the bug in the source. With `--jobs 2` the source is safe, but Godot processes went on running. Its main branch handles SIGTERM; that is not released.

## Tests

- `tests/Test-PlantedBugs.ps1`, in the prototype's patch: the places `Get-CodeDrops` finds in a GDScript and a C# text, and what it leaves out; a plain string over three lines; several copies where one cannot be made and another breaks at its second bug, where only the first can be made, and where none takes part, each time with every bug judged once; a run with 1 and with 3 workers gives the same `plantedBugs` but for `seconds`; a test that binds a fixed port still ends with every bug judged.
- The existing checks of that script need no change. `leftOut` grows.
- `RollbackTests.cs`: 100 seeds without a desync, and a table that only `RollbackTest` finds, reduced to 3 frames. `prototypes/02-sync-seeds/PlantedDesyncs.cs` holds the other faults of the table below with their exact counts. It is the evidence, not part of the change.
- `job-patterns.json`: `GdStatements` joins `PlantedBugs` under `"game-benchmark"` and `"field-test"` (`:40`, `:44`).
- Docs: `docs/json.md` (Planted bugs), `docs/reference.md:30`, `docs/help.md:26`, `README.md:174`, `godot-test-loop` (`:172`), `determinism` (section 5), `docs/determinism.md`, `docs/self-tests.md:151`, `docs/coverage.md` from its script.
- `AGENTS.md` names `GdStatements`.
- `changelog.d/planted-statements.md` (`Added:`), `changelog.d/rollback-test.md` (`Added:`).

## Proved so far

Linux only, 4 cores shared with other work, so times are rough. Prototypes: `prototypes/02-planter/`, `prototypes/02-sync-seeds/`. The whole of `Test-PlantedBugs.ps1` passes, its C# game included, on a kit that also had the patches of designs 03, 04, 06, 07, 08, 12 and 13 applied.

**Planted bugs, GDScript example, all places:**

| | Planted | Noticed | Missed | Timed out | Broken |
|---|---|---|---|---|---|
| Operators and numbers (today) | 73 | 52 | 18 | 1 | 2 |
| Statements, `true`/`false` | 72 | 45 | 26 | 1 | 0 |

| Workers | Operators | Statements |
|---|---|---|
| 1 | 103 s | 96 s |
| 2 (what 4 cores get) | 56 s | 52 s |
| 4 | 30 s | 35 s |

One run each. The verdicts were the same, bug by bug, with 1, 2 and 4 workers. With the two new tests, lines 188 and 264 are noticed (and one operator on 263), and nothing else changed.

**C# example**, 20 of the 1,011 statements and `true`/`false` that `Example.Core.Tests` reaches: all 20 compiled, 13 noticed, 7 missed, the same list with 1 and with 2 workers. 506 s with one worker, 325 s with two, on a busy machine. Each worker first builds and tests its own copy, so for a few C# bugs the gain is small.

**Desyncs**, 100 seeds of 3,600 frames, depth 7. "Seeds" is how many of them caught the planted fault. "Reduced to" is one failure of `RollbackTest`, that of the first seed that found the fault:

| Fault | One seed today | `SyncTest` | `RollbackTest` | Reduced to |
|---|---|---|---|---|
| Value refreshed every 8 frames, kept outside the state (`PoseCacheSim`, in the example today) | found | 100 | 100 | 9 frames |
| Table by frame, not cleared on load | missed | **0** | **100** | 3 |
| Cache of the last frame only | missed | 0 | 100 | 3 |
| Counter outside the state, rare | missed | 35 | 76 | 221 |
| Both players at the walls, rarer | missed | 7 | 8 | 899 |
| Order of a `HashSet` | found | 83 | 100 | 43 |
| Previous button outside the state | found | 100 | 100 | 61 |
| `double` saved as `float` | found | 90 | 85 | 30 |
| Value read only from round 5 on | found | 100 | 43 | 760 |
| Clock | missed | about 50 | 7 to 17 | does not repeat |
| `Random.Shared` | found | 77 | 61 to 66 | does not repeat |
| Four simulations without a fault | - | 0 | 0 | - |

- Neither check replaces the other, so both run. 100 seeds took 1.3 s for `SyncTest` and 0.4 s for `RollbackTest`.
- The reducer finds *a* short case, not the shortest, and how short depends on the failure it starts from. All 76 `RollbackTest` failures of the rare counter came down to between 23 and 607 frames (middle 99), its 35 `SyncTest` failures to between 23 and 143 (middle 63), the previous button's 100 `RollbackTest` failures to between 35 and 129 (middle 45).
- Faults that differ only between processes or machines (string hashes, `Math.Sin`) were not planted: neither check can see them, since both compare runs of one process. [01](01-banned-apis.md) covers those.

Not proved: Windows, games other than the example, a disk that really fills up (the test makes the copy fail in other ways).

## Work plan

1. **S** The string fix (D) with its test. Useful alone.
2. **S** The four tests (C).
3. **M** `Get-GdStatements` and `Get-CodeDrops` (A), docs.
4. **M** Workers (B), with the tests for a copy that fails.
5. **S** `RollbackTest`, `Reduce`, the seeds and the skill text (E). Independent of 1 to 4.

Stop B if two runs on the same code disagree on any verdict in CI. Stop A if owners of real games find that most missed deletions do not matter; then it goes behind a switch.

## Open questions for the owner

1. **Should statements share the number given to `-PlantBugs`?** Recommendation: yes. A separate number is one more thing to explain, and the order already mixes both kinds. The price: the GDScript example has 145 places and the limit is 100, so a full run on it (`-PlantIn all`) tries fewer operators than today. A run on changed lines, the default, rarely gets that far.
2. **At most 4 workers?** Recommendation: yes. In C# each one builds the game, and memory may run out before processors do. More than 4 were not measured. Half the cores is careful: on 4 cores, 4 workers were still faster than 2 for the GDScript example, with the same verdicts.
