# Prototypes for design 10, balance simulation

Tried on Linux with Godot 4.8, GUT 9.7.1 and .NET 10. No add-on is needed, and no display.

- `balance/`: goes to `res://tools/balance/` in a game. `duel_rules.gd` is the example's rules; a game writes its own.
- `balance.json`: the example, for the project's root. It fails on purpose: the dagger is too weak. Run
  `godot --headless --path . --script res://tools/balance/balance_run.gd -- --config=res://balance.json`. Exit code 1 is right.
- `test_balance.gd`: the gate a game copies to `res://test/`. With this example it fails, and names the weapon group.
- `test_balance_config.gd`: GUT tests for mistakes in `balance.json`, and for a script error in the rules or a bot.
- `BalanceSim.cs`: goes to `examples/csharp/src/Example.Core/Economy/`. `BalanceSimTests.cs`: goes to the tests project beside it, for
  `dotnet test examples/csharp/tests/Example.Core.Tests` (623 pass). Set `BAL_CFG` to the path of `balance.json` and
  `BAL_OUT` to the report it should write; the final version reads files beside the test instead.

Not in here: `tests/Test-Balance.ps1` and the shared report that it compares. No real game's rules were tried.
