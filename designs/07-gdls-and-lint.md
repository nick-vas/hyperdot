# gdls, lint, and a better edit check

The plan was to add gdls (a GDScript language server) as a fast check for agents, and gdstyle as an optional linter. We measured both against what Hyperdot has. **Neither is worth building.** gdls finds the same errors as today's edit hook, and gdstyle's findings are mostly noise. The measurements did show a real gap that neither tool closes: a misspelled method such as `sprite.set_texure()` passes every check until the line runs. A second look inside `editcheck.gd` closes most of it with Godot alone. This document designs that, plus a small `lint` runner that prints Godot's own warnings.

## Decision

| Part | Decision | Default |
|---|---|---|
| gdls in the hooks | **not worth building** | – |
| gdls as a companion | a short note in `docs/mcp.md`; it has a ready Claude Code plugin | off, the user installs it |
| gdstyle `lint` runner | **not worth building** | – |
| **Second look in `editcheck.gd`** | **build it**: a method, property or signal that a value of a known type cannot have, misspelled or made up. On a value typed only as `Node`, `Object`, `RefCounted` or `Resource` it finds misspellings alone | on, with the existing hook |
| `lint` runner with Godot's own warnings | optional, last | off, only when named |

No formatter in either case: gdstyle's broke 2 of the 5,578 files it changed.

## Today

- `hooks/hooks.json:11` runs `hooks/edit-check.ps1` after each Edit or Write. It finds Godot (`:63`), starts `ci/godot/tools/editcheck.gd` on the one file (`:69`), waits at most 20 s (`:77`), and hands Claude the engine's error lines (`:86`). `HYPERDOT_EDIT_CHECK=off` turns it off (`:36`).
- `editcheck.gd:24` loads the file and asks whether it compiles.
- `docs/mcp.md:39` offers minimal-godot-mcp as a companion. Its `get_diagnostics` needs the editor open; gdls does not.
- `docs/addons.md:159` lists `gdlint` and `gdformat`. The kit runs no linter.
- The runners are listed in `ci/godot/lib/Detect.ps1:327`.

### gdls against `editcheck.gd`

Planted edits, one at a time, in a script of a 27-file game: 21 mistakes, 2 valid edits, 2 that deserve only a warning.

| | `editcheck.gd` today | gdls | `editcheck.gd` with the second look |
|---|---|---|---|
| Mistakes found, of 21 | 14 | **the same 14** | **19** |
| Valid edits rejected | 0 | 0 | 0 |
| Unused variable, integer division | silent | warns | silent |
| Misspelled method, property or signal on a typed value | misses all 5 | misses all 5 | finds all 5 |
| `load()` of a missing file; a misspelling on an untyped value | missed | missed | missed |

Four of those five are misspellings, one is made up (`World.nope()`, a class of the game). So a second set has 16 names that do not exist, one short misspelling and 15 from Godot 3 or invented, each on a typed engine value: `CharacterBody2D.move_and_slide_with_snap`, `Sprite2D.set_image`, `Timer.begin`, `Camera2D.current` and so on. The second look finds **13 of 16**, and `editcheck.gd` today none. The three it misses are on a plain `Node` (2) and a plain `Resource` (1).

| Speed | 27 files | 521 files | 647 files |
|---|---|---|---|
| `editcheck.gd`, median | 276 ms | 156 ms | 274 ms |
| the whole hook, with PowerShell, median | 694 ms | 421 ms | 963 ms |
| gdls, an edit when it is already running | 1.4 ms | 1.8 ms | 1.8 ms |
| gdls, start to first answer | 77–102 ms | 107–246 ms | 128–275 ms |
| gdls, memory | 26 MB | 41 MB | 46 MB |

(4 cores shared with other work, so times vary by about half. Medians of 8 runs, 5 for the hook. The time of `editcheck.gd` depends on what the file loads, not on the size of the project: another file of the 647-file project took 720 ms.)

gdls is a hundred times faster, but Claude waits for this check once per edit, and most of the wait is starting PowerShell. gdls would not remove that. It would add a program to download, pin and update for no new finding.

Its 4.7 reading of a 4.8 project is mostly harmless. In Godot 4.8's own GDScript test suite (509 scripts with an expected result) it agrees on 466. Real differences are few: it rejects `@warning_ignore("onready_with_cast")` and `null` for a `StringName`, and misses two new errors. On gdUnit4 it reports 6 type errors that Godot does not.

### gdstyle against Godot's own warnings

On the kit's own GDScript gdstyle gave 8,704 findings. `node-name-pascal-case` was wrong 404 times of 404 and `no-self-assign` 21 of 21. The useful rules are three: `unreachable-code`, `duplicate-dict-key` and `self-comparison`. Godot has the first as a warning and the second as an error. That leaves one rule.

## Design

| File | Change |
|---|---|
| `ci/godot/tools/editcheck_names.gd` | new, 132 lines: the second look |
| `ci/godot/tools/editcheck.gd` | listen from the start; after a clean load, run the second look (12 lines) |
| `hooks/edit-check.ps1` | after the marker, keep only the names (2 lines) |
| `docs/coverage.md` | written again by `tests/Get-CoverageMap.ps1`: a new tool needs its row, and `Test-CoverageMap.ps1` fails without it |
| `tests/Test-EditCheck.ps1`, `tests/Test-StrictWarnings.ps1:55` | new cases; the new file joins the list |
| `docs/reference.md:135`, `docs/self-tests.md`, `changelog.d/edit-check-names.md` | what the hook now finds |
| `.github/scripts/job-patterns.json:31` | the pattern lists tools by name: `editcheck` becomes `editcheck(_names)?` (in the patch) |
| `docs/mcp.md` (after line 57), `docs/addons.md:159` | the gdls note; gdtoolkit is at 4.8.0 now, no longer idle |

No command, parameter or error code changes. The hook keeps its output format, its off switch and its silence when it cannot check.

### The second look

Godot can report these names. It does so in two warnings that are off by default, `unsafe_method_access` and `unsafe_property_access`, because a subclass may have the member. Turned on as they are, they are useless: 2,539 reports in 48 projects, untyped values not counted. The trick is to turn them on for one load and keep only names that **nobody** has.

```text
load the file as today
  error?  → report it as today, stop
print "@@editcheck second look"
raise the two warnings to errors, in memory only
load the file again, with a Logger that collects errors of this file
for each "The method X is not present on the inferred type T":
  T is Variant                                                  → drop
  an engine class that is or extends T has X                    → drop
  any .gd file of the project declares X, or a .cs file has it  → drop
  T is exactly Object, RefCounted, Resource or Node, and no near name → drop
  else print "@@editcheck name <file>:<line>: T has no method "X"; did you mean "Y"?"
```

```gdscript
# editcheck_names.gd  (extends Logger, so Godot 4.5 or later)
func look(path: String) -> Array[String]                    # the lines to report, at most 8
func _somebody_has(type: String, name: String) -> bool      # engine classes, then the project's scripts, read once
func _closest(key: String, names: Array[String]) -> String  # at most two slips, one for a short name; two letters swapped is one slip, as in flow_player.gd:453
```

Four details that cost us time:

1. **A changed setting reaches the compiler only when `settings_changed` is emitted**, which Godot does at the end of the frame. Do not wait for it: that runs the game's autoloads for more frames. Emit it: `ProjectSettings.settings_changed.emit()`.
2. The engine prints the raised warnings as errors, and that cannot be silenced, because the Logger then gets nothing either. So the tool prints a marker, and the hook reads only `@@editcheck name` lines when it sees one:

   ```powershell
   if ($lines -contains '@@editcheck second look') {
       $errors = @($lines | Where-Object { $_ -match '^@@editcheck name ' } | ForEach-Object { $_ -replace '^@@editcheck name ', '' })
   }
   ```
3. The Logger must listen from the first load. A script can compile while the engine logs an error. Then there is no second look, and the error is shown as today.
4. Use `Object` and `OS.call("add_logger", …)` in `editcheck.gd`, as `validate.gd:19` does. The file must still compile on Godot 4.4.

"No near name" for the four general types is the rule that keeps add-ons quiet. A `Node` whose class comes from a GDExtension that is not built on this machine, or that a tool adds at run time, has methods nobody can see. In the sample, 22 names on nodes were dropped for this reason. All 22 were on a plain `Node`; 21 exist in an add-on or a tool outside the project, and one is a real leftover from Godot 3. Nobody there types such a value as `Timer` or `Sprite2D`, so for these the rule is strict: 252 warnings on 13 more specific node types were all cleared by the lookup, and none was reported.

### The `lint` runner (optional)

`test -Runners lint` prints the warnings the editor shows and a headless run hides: unused variables, a redundant `await`, integer division. The same method: load each script, raise each warning that the project has at "Warn", load again, collect. It respects the project's own `[debug]` levels and `@warning_ignore`, so there is no rule list and no config file.

- New `ci/godot/tools/lint.gd`; `'lint'` in `Detect.ps1:327`; a case in `Runners.ps1` beside `'placement'` (`:481`); `'lint'` in the coverage exclusion at `hyperdot.ps1:611`; `docs/reference.md:27`, `docs/help.md:20`.
- Never detected, never fails. Findings go to `runnerResults[].warnings[]` with the four existing fields: `rule` is Godot's name (`unused_variable`), plus `file`, `line`, `message`. An unknown runner name stays `invalid-arguments`.

### The gdls note

One paragraph in `docs/mcp.md`: gdls answers in milliseconds without an open editor. The plugin `kurushimee/gdls-plugin` starts and stops it. It needs `gdls` on the `PATH`; there are builds for Linux and Windows x86_64 only. Leave `strict.profile` at `godot`: `strict` gave 355 reports instead of 13 on a 27-file game. Add `.gdls/` to `.gitignore`. It reads a 4.8 project as 4.7.

## Failure cases

| Case | Result |
|---|---|
| Godot 4.4 | no `Logger`, so no second look; the hook works as today |
| No Godot, no `.godot`, a file in `addons/`, C# | silent, as today |
| The second load crashes or takes over 20 s | silent. Nothing is lost: it runs only when the first look found nothing |
| A dynamic member (`_get`, `set_meta`) on a typed value | can be a false alarm. Silence it with `@warning_ignore("unsafe_property_access")` on that line, or type the value as `Variant` |
| **A made-up name on a plain `Node`, `Object`, `RefCounted` or `Resource`** (`node.destroy()`) | **missed**, on purpose; only a near misspelling is reported |
| A name that any script of the project declares, on another type | missed: the check asks whether anybody has it, not whether this value does |
| A library that is not installed on this machine | silent for values typed `Node`, `Object`, `RefCounted` or `Resource`. A false alarm if the game types the value as `Sprite2D`, say, and calls a method that only the missing class has. None in the sample |
| Big project, name not found | reads every script once: about 0.6 s more on 647 files, only when there is something to report or rule out |
| The project already sets the two warnings to "Error" | the first look reports them, as today |

## Tests

- `Test-EditCheck.ps1`: `slip.gd` must report `Sprite2D has no method "set_texure"; did you mean "set_texture"?` and `PackedScene has no method "instance"`. `invented.gd` must report four made-up or short names on a `CharacterBody2D`, a `Sprite2D` and a `Timer`. `fine.gd` must be silent: a method that a subclass has, one that another script declares, one of an unknown add-on on a `Node`, and one on a `Variant`.
- `Test-StrictWarnings.ps1`: the new tool compiles when every warning is an error.
- For `lint`: `tests/Test-Lint.ps1` with a small `tests/lint-fixture` (one unused variable, one that is ignored by annotation, one warning the project turned off), a row in `docs/self-tests.md` and in `job-patterns.json`, and `docs/coverage.md` written again, as in step 1.

## Proved so far

The patch is in `prototypes/07-editcheck-names/hyperdot.patch`; the runner's core is `godot_warnings.gd` beside it. Godot 4.8.0, Linux.

- `Test-EditCheck.ps1` with the cases above, `Test-StrictWarnings.ps1`, `Test-SelectJobs.ps1` and `Test-PowerShellPatterns.ps1` pass. `Test-CoverageMap.ps1` passes once the map is written again.
- 19 of 21 planted mistakes, against 14 today, and 13 of 16 names from the second set, against none (above).
- False alarms: **none in 4,173 scripts of 48 projects**, 10 of them the kit's own benchmark games (another 925 scripts do not compile here, mostly for want of an add-on). It gave 10 reports in 3 projects. Each was checked against the code, and each names something that does not exist, such as `Array.empty()` from Godot 3.
- Cost for a clean file: not measurable (146 ms of CPU time against 140). When there is something to look up: 0.6 s more on the 647-file project.
- The autoloads run exactly as long as today (one frame), checked with an autoload that prints.
- Warnings runner: 3 warnings in the 27-file game in 1 s, 58 in gut (308 files) in 2.5 s, 22 in gdUnit4 and 51 in Pandora in 12 to 17 s. They were not checked one by one.

Not proved: Windows, macOS, Godot 4.4 to 4.7, C# projects that call into GDScript, and how often an agent makes these mistakes.

## Work plan

1. **S** The second look and its tests, which are in the patch. The docs, the changelog fragment and `docs/coverage.md` are not.
2. **S** The gdls note and the corrected gdtoolkit line.
3. **M** The `lint` runner, only if question 2 is answered yes.

Stop at step 1 if the first weeks show more than a few false alarms: a hook that is wrong teaches the agent to ignore it.

## Open questions for the owner

1. May the hook say "nobody has this method" when the project loads classes at run time that the check cannot see? **Recommendation:** yes. The message goes to the agent as a note and never blocks.
2. Is the `lint` runner wanted at all? **Recommendation:** wait. Agents can already see these warnings through the editor, and none of them breaks a game.
