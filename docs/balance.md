# The balance simulation

Is a fight too easy, too long, or won by one weapon? This plays a game's rules thousands of times with a bot, without a scene,
and holds the win rate, the length and the gap between choices to the bands the design asks for. In GDScript copy
`ci/godot/templates/balance/` to `res://tools/balance/`; in C# take `Economy/BalanceSim.cs` and `Determinism/Replay.cs` of
`examples/csharp/src/Example.Core`. The same file, seed and rules give the same report in both. There is no runner of its own:
the game calls it from a GUT or xUnit test, so `test` gates it.

## What the game provides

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

## The input: `balance.json`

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

- `expect` takes `winRate`, `unfinished`, or any metric with `.mean`, `.p10`, `.median` or `.p90`. `turns` is always there; `n` in the report says how many games gave the metric. `null` is no limit.
- `turns.p10` with a minimum is a floor time: give it to the strongest character.
- `maxGap` compares the best and the worst scenario of a group: does one option win far more than its share?
- A game that reaches `maxTurns` is `unfinished`, never a loss, and fails unless `expect` allows some.
- An unknown key is an error, also inside `groups`. So is a group that only one scenario or none uses, and a scenario whose
  group is not listed. A misspelt check is never a check that did not run.
- What is in `set` goes to the rules. They should refuse a key they do not know (`push_error()`, in C# an exception; both stop the run), because the simulation cannot.

## Command line and output

```bash
godot --headless --path . --script res://tools/balance/balance_run.gd -- --config=res://balance.json --out=balance-report.json --games=5000 --seed=7
```

Exit code 0: no band failed. 1: one did. 2: nothing was measured. The last line printed is the report. For the file above
(only the first scenario, and some of its values, shown):

```json
{ "schema": "hyperdot-balance/1", "ok": false, "seed": 1,
  "scenarios": [ { "name": "sword", "bot": "careful", "games": 2000, "results": { "lose": 521, "win": 1479 },
    "winRate": 0.7395, "winRate95": [0.7198, 0.7583],
    "stats": { "turns": { "n": 2000, "mean": 11.006, "p10": 10.0, "median": 11.0, "p90": 12.0 } },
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

## What the numbers mean

**A win rate is a sample.** Each has a 95% range (Wilson's). A check fails only when the whole range is outside the band, passes when it is all inside, and is otherwise `unclear`, which does not fail. Only win rates and gaps have such a range; means and percentiles are judged as they come out, so give them room. A gap is judged from the ends of its members' ranges, which is wider than 95%. In 200 runs of 500 games with the limit exactly at the true rate, 6 failed, 9 passed and 185 were unclear. With the limit 5 points lower, none failed and 57 were unclear.

**Two streams of luck per game.** The rules and the bot draw from different streams, both made from the seed and the game's number. Game 17 then has the same luck before and after you change a number. For enemy health 45 to 47 over 500 games, the measured effect varied by 1.3 points (standard deviation) with the same seed, and 2.9 with another. The same certainty needs about five times fewer games.

**Seeds are mixed first** (splitmix64). Unmixed neighbours (1, 2, 3) gave first draws 0.27 apart on average, where 0.33 is right.

**A script error is not measured.** Godot goes on after an error in the rules, so those games would still be counted. `BalanceSim.run`
listens with a `Logger` and stops at the first one, with exit code 2. In C# the exception goes up to the test.

## When it goes wrong

| Case | What happens |
|---|---|
| The rules file does not exist, or does not extend `balance_rules.gd` | `balance-no-rules`, exit 2 |
| An error in the rules or the bot (`push_error()` too), a bot name the rules do not know, or a metric that is no finite number | `balance-rules-failed`, exit 2, with the scenario, the error, the file and the line; no win rates |
| A mistake in `balance.json` | `invalid-balance`, exit 2, naming every mistake |
| A wrong option, or a report that cannot be written | `invalid-arguments`, exit 2 |
| The rules use `randf()` or the clock | Two runs differ. Run it twice in a test and compare |
| An endless loop inside one `act` | Nothing stops it from inside; in `test`, the kit's time limit does |
| Too slow | Lower `games`; the ranges widen and more checks turn `unclear` |
| The bot plays badly | The number is about the bot. Use a bad bot and a good one, and read both. No bot replaces a playtest |

200,000 games of the example's duel took 7.7 s in GDScript and 0.9 s in C# (Release; Linux, December 2026). A real-time game steps
its rules by a fixed tick. No real game's rules were tried.
