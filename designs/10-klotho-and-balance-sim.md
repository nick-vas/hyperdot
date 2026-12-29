# Klotho as an option, and a balance simulation template

Two additions that share one idea: run a game's rules without a scene, many times, and compare the results. First, Klotho, a
C# framework for rollback netcode, becomes a documented choice beside the kit's own rollback code. Second, `progression` gets
what it asks for but does not ship: a small headless simulation that plays the rules with a bot and says whether a fight is
too easy, too long, or won by one weapon.

## Decision

- **Klotho: documentation only.** A section in `docs/determinism.md`, and the row and skill lines that design 09 holds. The kit's own `RollbackSession` stays the default. Klotho is not installed or copied.
- **Balance simulation: a template in both languages.** GDScript in `ci/godot/templates/balance/`, C# in
  `Example.Core/Economy/BalanceSim.cs`. Same input file, same seed, same report.
- **No new test runner.** A game calls the simulation from its own GUT or xUnit test, so `test` already gates it.

Not done: no Klotho sample game, no graphs, no search for the best numbers. The template takes the idea of godot-autosim
(rules, a bot, many games, a win rate) and none of its code.

## Today

| Fact | Where |
|---|---|
| `IDeterministic` (`Save`, `Load`, `Step`, `Checksum`) and `DeterminismCheck` (`Record`, `Verify`, `SyncTest`) | `examples/csharp/src/Example.Core/Determinism/Replay.cs:8`, `:21-56` |
| The kit's rollback session, for any `IDeterministic` | `examples/csharp/src/Example.Core/Net/Rollback.cs:90` |
| `determinism` names Backdash as the only rollback library | `.agents/skills/determinism/SKILL.md:128` |
| Klotho is listed as "not confirmed" | `docs/determinism.md:140` |
| "A headless balance test runs each encounter ... and fails below a floor time", with no code for it | `.agents/skills/progression/SKILL.md:43-45` |
| "flag an encounter where one option wins far more than its share" | `.agents/skills/progression/SKILL.md:48-49` |
| `EconomySim` covers currencies, not fights | `examples/csharp/src/Example.Core/Economy/EconomySim.cs:20` |

## Design A: Klotho

### What it is, and what it replaces

[Klotho](https://github.com/xpTURN/Klotho) 0.21.0 (Apache-2.0) is a whole framework: its own fixed-point numbers, entities,
physics, navigation, networking, reconnect, spectators and replays. The kit's templates are small parts for a simulation you wrote.

| | The kit's `RollbackSession` | Klotho |
|---|---|---|
| Your simulation | Any C# class with four methods | Klotho's components and systems, `FP64` numbers |
| Physics, navigation | Yours | Included, fixed-point |
| Transport | Yours | LiteNetLib (UDP) |
| Join late, reconnect, spectate | No | Yes |
| Players | Two | More; its README names 2 to 4 for P2P action |
| Size | 285 lines you can read | A prebuilt DLL, plus adapter source |

**Use it when** the game is C#, needs more than two players or its own physics under rollback, and no gameplay is written yet.

**Do not use it when** the game is GDScript, uses Godot's physics for gameplay, is turn-based, trusts a server (use Nebula or
`SceneMultiplayer`), or already has a simulation. Moving one over means rewriting it on Klotho's types.

### How a game adopts it

1. Unzip the release's `addons/klotho/` into the game. Commit it.
2. Add `<Import Project="addons/klotho/Klotho.props" />` to the game's csproj. Keep `net10.0` and `Godot.NET.Sdk/4.8.0`.
   Klotho's docs and samples say `net8.0`; its DLL works from a `net10.0` game.
3. Put the simulation in one folder, and name it in `architecture.json`: `"simulation": ["Sim"]`, with
   `"nondeterministic-sim": "error"`. The rule leaves `addons/` out (`ci/godot/lib/Architecture.ps1:279-286`). Klotho's own
   analyzer also flags floats, in classes that use its types.
4. Run `doctor` and take the `assets.json` entry it offers. Add one each for LiteNetLib and Newtonsoft.Json, which it does not see.

### The kit's checks on a Klotho game

A short adapter puts Klotho behind the kit's interface, so `Record`, `Verify` and `SyncTest` run on it unchanged:

```csharp
sealed class KlothoSim(EcsSimulation sim) : IDeterministic<byte[], IReadOnlyList<ICommand>>
{
    readonly List<ICommand> _commands = [];
    public byte[] Save() => sim.SerializeFullState();
    public void Load(byte[] state) => sim.RestoreFromFullState(state);   // also clears Klotho's own snapshots: tests only
    public void Step(IReadOnlyList<ICommand> input) { _commands.Clear(); _commands.AddRange(input); sim.Tick(_commands); }
    public ulong Checksum() => (ulong)sim.GetStateHash();
}
```

Klotho has its own `SyncTestRunner`. Both ran on its verification systems plus one that reads input, 3,000 ticks, faults planted:

| Planted fault | Kit, depth 1 | Kit, depth 7 | Klotho, distance 1 | Klotho, distance 7 |
|---|---|---|---|---|
| None | passes | passes | passes | passes |
| A counter in a system's field, not in the state | tick 4 | tick 4 | tick 3 | tick 7 |
| A field refreshed every 8 ticks | **missed** | tick 4 | tick 8 | tick 8 |

**The two count differently.** Klotho goes back `checkDistance` ticks and runs one more than that, so `checkDistance: 6` re-runs
as many ticks as the kit's `depth: 7`. The skill must say so. Otherwise someone copies the 7 from one to the other.

Keep both. Klotho's needs no adapter and can run in a development build. The kit's gives the replay check: with the input of tick 137
changed, `Verify` found it at the next checkpoint, tick 180.

One warning for the page: Klotho's bundled verification program creates commands that no system in it reads, so it does not test
input. A game needs a SyncTest over a recorded session of its own.

### Text

`docs/determinism.md` gets a section "Klotho" before "Not confirmed": the table of differences, the steps, the adapter and the
measurements. Line 140 becomes "Photon Quantum details; Backdash and Rapier were not tried." The row and the lines for
`determinism`, `rollback-field.md` and `progression` are in design 09, ready to paste.

## Design B: the balance simulation

### Files

| File | What it is | Lines in the prototype |
|---|---|---:|
| `ci/godot/templates/balance/balance_sim.gd` | Runs the scenarios and judges them | 219 |
| `ci/godot/templates/balance/balance_rules.gd` | What a game must provide; also the random bot | 21 |
| `ci/godot/templates/balance/luck.gd` | The random numbers, equal to `DeterministicRandom` | 43 |
| `ci/godot/templates/balance/balance_run.gd` | The command line | 38 |
| `examples/csharp/src/Example.Core/Economy/BalanceSim.cs` | The C# twin | 202 |
| `examples/csharp/tests/Example.Core.Tests/BalanceSimTests.cs`, `balance-example.json`, `balance-report.json` | A small duel, its bands, and the report both languages must give | |
| `tests/balance-fixture/` | The same duel in GDScript, with a GUT test | |
| `tests/Test-Balance.ps1` | The self-test | |

A game copies the folder to `res://tools/balance/`.

### What the game provides

```gdscript
extends "res://tools/balance/balance_rules.gd"
func start(settings: Dictionary, luck: Luck) -> Variant        # a new game; settings is the scenario's "set"
func actions(state: Variant) -> Array                          # what can be done now, never empty
func act(state: Variant, action: Variant, luck: Luck) -> void
func result(state: Variant) -> String                          # "" while it goes on, then "win", "lose", or a word of yours
func metrics(state: Variant) -> Dictionary                     # numbers to keep: health left, gold, seconds
func bot(name: String) -> Callable                             # func(state, actions, luck) -> action
```

In C#, `IBalanceRules<TState, TAction>` has the same six methods, and a bot is a `BalanceBot<TState, TAction>`. The rules must be the
code the game runs. A second copy written for the test measures the copy.

### The input: `balance.json`

```json
{ "schema": "hyperdot-balance/1", "rules": "res://tools/balance/duel_rules.gd", "seed": 1, "games": 2000, "maxTurns": 200,
  "scenarios": [
    { "name": "sword", "bot": "careful", "group": "weapon", "set": { "weapon": "sword", "enemyHp": 45, "enemyHit": 8 }, "expect": { "winRate": [0.5, 0.99], "turns.p10": [3, null] } },
    { "name": "axe", "bot": "careful", "group": "weapon", "set": { "weapon": "axe", "enemyHp": 45, "enemyHit": 8 } },
    { "name": "dagger", "bot": "careful", "group": "weapon", "set": { "weapon": "dagger", "enemyHp": 45, "enemyHit": 8 } },
    { "name": "mashing", "bot": "random", "set": { "weapon": "sword", "enemyHp": 45, "enemyHit": 8 }, "expect": { "winRate": [0.05, 0.6] } }
  ],
  "groups": { "weapon": { "maxGap": 0.15 } } }
```

- `expect` takes `winRate`, `unfinished`, or any metric with `.mean`, `.p10`, `.median` or `.p90`. `turns` is always there. `null` is no limit.
- `turns.p10` with a minimum is the skill's "fails below a floor time", for the strongest character.
- `maxGap` compares the best and the worst scenario of a group: the skill's "one option wins far more than its share".
- A game that reaches `maxTurns` is `unfinished`, never a loss, and fails unless `expect` allows some.
- An unknown key is an error, also inside `groups`. So is a group that only one scenario or none uses, and a scenario whose
  group is not listed. A misspelt check is never a check that did not run.
- What is in `set` goes to the rules. They should refuse a key they do not know, because the simulation cannot.

### Command line and output

```bash
godot --headless --path . --script res://tools/balance/balance_run.gd -- --config=res://balance.json --out=balance-report.json --games=5000 --seed=7
```

Exit code 0: no band failed. 1: one did. 2: nothing was measured. The last line printed is the report. For the file above
(only the first scenario, and some of its values, shown):

```json
{ "schema": "hyperdot-balance/1", "ok": false, "seed": 1,
  "scenarios": [ { "name": "sword", "bot": "careful", "games": 2000, "results": { "lose": 521, "win": 1479 },
    "winRate": 0.7395, "winRate95": [0.7198, 0.7583],
    "stats": { "turns": { "mean": 11.006, "p10": 10.0, "median": 11.0, "p90": 12.0 } },
    "checks": [ { "key": "winRate", "value": 0.7395, "verdict": "inside", "message": "winRate is 0.7395, wanted 0.5 to 0.99" }, ... ] }, ... ],
  "groups": [ { "name": "weapon", "best": "axe", "worst": "dagger", "gap": 0.3935, "checks": [ ... ] } ],
  "failed": ["weapon: gap is 0.3935, wanted at most 0.15"],
  "unclear": ["mashing: winRate is 0.0455, wanted 0.05 to 0.6 (95%: 0.0372 to 0.0555; play more games)"] }
```

Errors are `{ "ok": false, "error": { "code", "message" } }`: `invalid-balance`, `balance-no-rules`,
`balance-rules-failed` or `invalid-arguments`. In C#, `BalanceSim.Run(config, rules)` returns the same document as a `JsonObject`.

In a game, this test file is the whole gate:

```gdscript
extends GutTest

const BalanceSim := preload("res://tools/balance/balance_sim.gd")


func test_every_fight_is_inside_its_band() -> void:
	var report := BalanceSim.run(JSON.parse_string(FileAccess.get_file_as_string("res://balance.json")))
	assert_true(report.ok, str(report.get("failed", report.get("error"))))
```

### Tricky parts

**A win rate is a sample.** Each has a 95% range (Wilson's). A check fails only when the whole range is outside the band, passes when it is all inside, and is otherwise `unclear`, which does not fail. In 200 runs of 500 games with the limit exactly at the true rate, 6 failed, 9 passed and 185 were unclear. With the limit 5 points lower, none failed and 57 were unclear.

**Two streams of luck per game.** The rules and the bot draw from different streams, both made from the seed and the game's number. Game 17 then has the same luck before and after you change a number. For enemy health 45 to 47 over 500 games, the measured effect varied by 1.3 points (standard deviation) with the same seed, and 2.9 with another. The same certainty needs about five times fewer games.

**Seeds are mixed first** (splitmix64). Unmixed neighbours (1, 2, 3) gave first draws 0.27 apart on average, where 0.33 is right.

**Unsigned numbers in GDScript.** `>>` keeps the sign and `%` of a negative number is negative. `luck.gd` masks the first and takes the second in two steps. That is what makes it equal to `DeterministicRandom`.

**A script error must not hang Godot.** After an error in `_init`, Godot runs on for ever. `balance_run.gd` calls `quit(2)` first, and a later `quit` replaces the code.

**A script error must not be measured.** Godot goes on after an error in `act`, so the games would still be counted. `BalanceSim.run`
listens with a `Logger` and stops at the first one, with exit code 2. In C# the exception goes up to the test.

## Failure cases

| Case | What happens |
|---|---|
| A rules file that does not exist | `balance-no-rules`, exit 2 |
| A script error in the rules or the bot, or a bot name the rules do not know | `balance-rules-failed`, exit 2, with the scenario, the error, the file and the line. The report has no win rates |
| A misspelt key or group in `balance.json` | `invalid-balance`, exit 2, with each mistake |
| A fight nobody can finish | `unfinished` fails, by name |
| The rules use `randf()` or the clock | Two runs differ. A game's test should run twice and compare |
| An endless loop inside one `act` | Nothing stops it from inside. The kit's process limit does, in `test` |
| A slow simulation | Lower `games`; the ranges widen and more checks turn `unclear` |
| The bot plays badly | The number is about the bot. Use a bad bot and a good one, and read both. No bot replaces a playtest |
| Klotho: a new version changes its hashes | Its replays stop matching. Pin the version, and put it in the replay's build id |
| Klotho: Windows, macOS, ARM | Not run here. A game that ships there compares checksums across CI jobs, as `determinism` section 6 says |

## Tests

- `tests/Test-Balance.ps1`: the fixture passes with fair weapons; fails by name with the planted dagger; same seed gives the same file; a
  copy that ignores the seed fails; a stalemate fails; an error in the rules stops the run; each mistake in `balance.json`, those in
  `groups` too, gives its message. It compares the GDScript report with
  `balance-report.json`, which `BalanceSimTests` also compares, so the twins cannot drift.
- `job-patterns.json`: add `balance` to the template line of `measure`. In `self-test.yml`, after `Test-NetSim.ps1` (line 612).
- A row in `docs/self-tests.md`, a new `docs/coverage.md`, the schema in `docs/json.md`, the template in `AGENTS.md`, in
  `ci/godot/templates/LICENSE.md` and in the list at `docs/usage.md:18`.
- `changelog.d/balance-sim.md` (`Added: ...`) and `changelog.d/klotho-option.md` (`Added: ...`).

## Proved so far

**Klotho**, on Linux, .NET 10, Godot 4.8:

- Its P2P sample, with two values changed (SDK 4.8.0 and `net10.0`), passes the kit's build, `validate`, `architecture` with
  `nondeterministic-sim` as an error on its `Sim` folder, and `smoke`. The sample's two-player match was not played through the kit.
- The adapter and the table above, from two runs. The matching depth (6 and 7) comes from reading `SyncTestRunner.cs` and from the missed fault at depth 1.
- 9,152 of its tests pass, and its hashes are equal across runs and between Godot and plain .NET.

**Balance simulation**, both languages:

- **The same report from both**, value for value, over 8,000 (the file above) and 200,000 games. Run twice, the same file. The same under a German locale (C#).
- It found a real mistake in the example: the dagger wins 36% where the sword wins 74%. With the dagger fixed, it passes. With a stronger
  sword planted, it fails and names the group.
- 200,000 games take 7.7 s in GDScript and 0.9 s in C# (Release), with the start of the program.
- Every mistake in the failure table above gives its message: `test_balance_config.gd` and the C# tests plant them.
- Through the kit: `test` with `validate` and `gut` fails with "weapon: gap is 0.3935, wanted at most 0.15".
- The C# file sits in a copy of `Example.Core`; all 623 tests there pass, 8 of them for this.

Not proved: a real game's rules, real-time games (the caller must step them by a fixed tick), and `Test-Balance.ps1`, which is not written. Prototypes: `prototypes/10-balance-sim/` and `prototypes/10-klotho-check/`.

## Work plan

1. **S** Klotho's section, with its row and lines from design 09.
2. **M** The C# twin, its duel, and the shared input and report.
3. **M** The GDScript template, the fixture and `Test-Balance.ps1`.
4. **S** The `progression` sentence of design 09, docs and changelog.

Stop after step 1 for Klotho: do not build a sample to maintain. Stop before step 2 if your own game's rules cannot be called without
a scene. Fix that first; `patterns` covers it.

## Open questions for the owner

1. **Should an `unclear` result fail?** Recommended: no. It is printed, and a run with more games settles it. A strict game can check `unclear` too.
2. **Where should the C# code live?** Recommended: `Example.Core/Economy`, beside `EconomySim`, because it needs no Godot.
3. **Is Klotho worth a try in a real game first?** Recommended: yes, before the skill says more than "an option".
