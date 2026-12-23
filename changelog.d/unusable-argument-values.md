Fixed: Argument values the kit cannot use are refused with `invalid-arguments`, naming the parameter and the value, before Godot starts (#536).
- A negative or too large number, or `NaN`, no longer turns a limit off: `test -MinCoverage -5`, `bench -BudgetMs -5` and `shot -MaxChangedPercent -3` passed.
- `status -TimeoutSec -1` and `init -PluginSource nowhere` printed no JSON at all.
- `-Resolution` takes sides from 1 to 16384, and `-GodotVersion` only what is written like a release (`4.7.2`, `4.8-rc1`).
- A Godot version that does not exist stops at once with the new code `unknown-godot-version`, not after four attempts with `download-failed`.
- `brief -Do start` with an empty `-TextFile` says so.
