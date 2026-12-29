# Four new `architecture` rules

An agent writes a save to `res://`, asks for an input action that is not in the project, moves something by the same amount every frame, or changes a material that every copy of a scene shares. All four look fine in a short test on one machine. The first breaks once the game is installed, the third on a faster screen, the fourth when the second enemy spawns. These rules name the line, without starting Godot. The idea comes from unslop-godot (rules K007, R002, D001 and K001) and Godotwright (`api/unknown-input-action`); the detection below is our own.

## Decision

| Rule | Default | Languages | Take it? |
|---|---|---|---|
| `save-to-res` | warning | GDScript, C# | yes |
| `unknown-input-action` | warning | GDScript, C# | yes |
| `frame-dependent-step` | warning | GDScript, C# | yes |
| `shared-resource-edit` | warning | GDScript only | last, as its own change: it is over a quarter of the code and found one line in 166 projects |

- They go into the existing runner (`ci/godot/lib/Architecture.ps1`), not into a new tool. A new rule is a warning unless `architecture.json` says otherwise, as today.
- Not done: following a value through a function call, C# for shared resources, autofix, a dependency on Node.js.
- Kept honest: **in 166 public projects the rules found one clear mistake that was not planted on purpose.** Two rules found nothing. The sample is mostly libraries and demos, which are not what an agent writes for a new game. The value rests on agent-written games, which we have not measured; step 5 does that.

## Today

- Rules and their texts: `ci/godot/lib/Architecture.ps1:10`. Default severity and `architecture.json`: `Get-ArchitectureConfig`, same file.
- The scan reads each script once, line by line, from `Architecture.ps1:317`. It already has what the new rules need: `Get-ScriptCode` (`:93`, text without comments and strings), `Get-PerFrameLines` (`:155`, bodies of `_process`), `Get-CallArguments` (`:186`), `Test-DeltaWeight` (`:204`).
- Test folders and `addons/` are skipped by `Get-ArchitectureScripts` (`:280`).
- Nearest rules: `untrusted-load` covers loads from `user://` (`:373`), not saves to `res://`. `frame-dependent-lerp` covers lerps in `_process` (`:391`), not plain steps.
- A flow fails on an unknown action (`ci/godot/tools/flow_player.gd:261`), and Godot logs an error when the game asks for one. Both need the line to run; the rule does not.

What Godot 4.8.0 does, measured with a small game packed into a `.pck` and started with `--main-pack`:

| In an exported game | Result |
|---|---|
| `FileAccess.open("res://save.json", WRITE)`, `ResourceSaver.save`, `ConfigFile.save` | **succeed**: the file lands in the folder the game was started from |
| the same, started from a folder that cannot be written | fail (`File not found`, `Can't open`) |
| `DirAccess.make_dir_recursive_absolute("res://saves/x")` | fails always |
| `Input.is_action_pressed("nope")` | `false`, and one `The InputMap action "nope" doesn't exist.` error per call |

So a save to `res://` works on the developer's machine and in a downloaded zip, and stops working in a protected install folder. The rule text says this.

## Design

| File | Change |
|---|---|
| `ci/godot/lib/Architecture.ps1` | four entries in `$script:ArchitectureRules`; the functions below; the calls in `Get-ArchitectureFindings` |
| `tests/architecture-fixtures/<rule>/` ×4, `expected.json` | new fixtures with `expected-lines.json` |
| `tests/architecture-fixtures/clean/project.godot`, `per-frame-alloc-action/project.godot` | add the `pause`, `move_left` and `move_right` actions their scripts use |
| `tests/architecture-fixtures/per-frame-lookup/architecture.json` | turn `frame-dependent-step` off (its `player.gd:19` does `$Sprite.rotation += 0.1`) |
| `tests/structure-scan.txt` | new pin from `tests/Test-Structure.ps1 -UpdatePin` |
| `tests/engine-claims/claims.gd`, `tests/Test-EngineClaims.ps1` | one more claim: the rule's list of built-in actions equals the engine's (in the patch) |
| `docs/reference.md` (rule table, line 234), `docs/self-tests.md`, `changelog.d/architecture-rules.md` | rule rows, test row, `Added:` line |
| skills `saves`, `input`, `math`, `patterns` | one sentence each that names the rule, as `math/SKILL.md:103` does for the lerp |

No new command, parameter or error code. Findings keep their shape (`rule`, `severity`, `file`, `line`, `message`). Raising `$script:ArchitectureRevisions` is not needed: `status` leaves out a rule that the old baseline did not have (`ci/godot/lib/Structure.ps1:233`).

### Rule texts

```powershell
'save-to-res'          = 'Writes to res:// at run time: in an exported game that is the pack, so the file lands in the folder the game was started from, or nowhere; save under user:// (saves)'
'unknown-input-action' = 'Asks for an input action the project does not have, so it is never pressed and Godot logs an error each time (input)'
'frame-dependent-step' = 'Moves by the same amount every rendered frame, so it runs faster at higher frame rates and ignores time scale; multiply by delta (math)'
'shared-resource-edit' = 'Changes a resource that every copy of this scene shares, so all of them change; duplicate() it in _ready, or set resource_local_to_scene (patterns: Flyweight)'
```

### New functions

| Function | Returns |
|---|---|
| `Get-ScriptTexts([string]$Uncommented, [bool]$IsCSharp)` | name → text, for a `const` or a variable set once to a literal |
| `Resolve-TextArgument([string]$Argument, [hashtable]$Texts)` | the text of an argument, or `$null`. `DIR + "/x"` and `"res://%d" % n` give the text they start with |
| `Get-EnclosingLines([string[]]$Code, [int]$Index)` | the `if`, `for` and function lines around a line, by indentation |
| `Get-ConditionsAbove([string[]]$Uncommented, [int]$Index)` | every condition a line depends on, with the result it had: the `if` around it, the `if` before its `else`, and an earlier `if x: return` |
| `Test-EditorCondition([string]$Condition, [bool]$Result)` | whether that result means "this is the editor"; reads `not`, `!`, `and`, `or`, `== false` and brackets. `Split-Condition` and `Get-LineCondition` help it |
| `Test-EditorScript([string]$Uncommented, [string]$ResPath, [bool]$IsCSharp)` | whether the file runs in the editor or as a tool |
| `Find-ResWrite([string]$Line, [hashtable]$Texts)` | the `res://` path a line writes to |
| `Get-ProjectActions([string]$ProjectDir, [string]$ProjectGodot)` | every action the project has, or `$null` when it cannot be known |
| `Find-ActionNames([string]$Line, [hashtable]$Texts)` | the action names on a line |
| `Test-ConstantStep`, `Find-ConstantStep([string[]]$Code, [int]$Index, [string]$Text)` | the step, or `$null` |
| `Get-SharedResources`, `Find-SharedEdits` | resources shared by copies of a scene; lines that change them |

### `save-to-res`

```powershell
$script:ResWriters = '(?i)(?<k>\bFileAccess\.open\w*|\bResourceSaver\.save|\bDirAccess\.(make_?dir|remove|rename|copy)\w*absolute|' +
    '\.save(_?(png|jpg|webp|exr|dds|to_?wav|encrypted(_?pass)?))?)\s*\('
```

`FileAccess.open` counts only when its second argument contains `WRITE`. The path is the second argument of `ResourceSaver.save`, `rename` and `copy`, else the first. Case is ignored and `_` is optional, so one pattern reads both languages.

Not reported, because the sample was full of them: `@tool` and `[Tool]` files; classes that extend `Editor…`, `SceneTree`, `MainLoop`, `GutTest` or `GdUnitTestSuite`; files under `tools/`, `tool/`, `editor/` or `selftest/`; a line that runs only in the editor or a debug build (`OS.has_feature("editor")`, `Engine.is_editor_hint()`, `OS.is_debug_build()`).

The last one needs the direction of the condition, not just its words. A save under `if not OS.has_feature("editor")` runs only in the exported game, which is the very fault the rule is for:

| Code | Reported? |
|---|---|
| `if OS.has_feature("editor"):` save | no |
| `if not OS.has_feature("editor"):` save, or the `else` of the line above | **yes** |
| `if not OS.has_feature("editor"): return`, then save | no |
| `if OS.has_feature("editor"): return`, then save | **yes** |
| `if OS.has_feature("editor") or x:` save | **yes**; with `and`, no |

### `unknown-input-action`

Known actions are:

1. Godot's own. 94 on 4.8.0, 73 without the `.macos` variants. They are listed in the file, so a typo such as `ui_acept` is found too. The patch adds a claim to `Test-EngineClaims.ps1` that compares the list with the engine's.
2. The keys of `[input]` in `project.godot` and `override.cfg`. Do not use `Get-ProjectSectionKeys` (`ci/godot/lib/Status.ps1:413`): it misses quoted names such as `"look left"`.
3. Names given to `InputMap.add_action` anywhere, add-ons included. **If one of those names is not a literal, the rule stays silent for the whole project.**

Two patterns are needed: `is_action*` on anything (an `InputEvent` or `Input`), but `get_axis`, `get_vector`, `action_press` and similar only on `Input.`, because games name their own functions like that. A name that the same file passes to `InputMap.has_action` is not reported.

### `frame-dependent-step`

Only in `_process` and `_Process` (the physics tick has a fixed rate). A line counts when it adds a constant to `position`, `rotation`, `scale`, `offset`, `zoom`, `fov`, `progress`, `modulate` or `size` (also `x = x + 2`), or calls `rotate…`, `translate…` or `move_local_…` with constants. A constant is a number, a vector of numbers, or a name set once to a number. `position.x += speed` with `@export var speed := 4.0` is therefore found; unslop-godot misses it.

Four guards keep it quiet. The first three come from real false alarms:

```powershell
# 1. Under a condition, only a held key counts: `if position.x < -320: position.x += 640` wraps a background once.
foreach ($condition in $conditions) {
    if ($condition -notmatch '(?i)is_?(action|key|physical_?key|mouse_?button|joy_?button)_?pressed\s*\(' -or $condition -match '^else\b|\bnot\b|!') { return $null }
}
# 2. Set from something else earlier in the same body, so nothing adds up: LookAt(target); RotateObjectLocal(Vector3.Up, Mathf.Pi);
if ($above -match '(?i)^([$%\w/.]+\.)?(look_?at(_from_position)?|(global_?)?(position|rotation(_?degrees)?|scale|transform|basis)(\.\w+)?\s*=(?!=))') { return $null }
# 3. The name is set again somewhere, or from delta: it is not a constant.
# 4. Once per press: inside `if ...just_pressed(...)`, or after `if not ...just_pressed(...): return`.
```

### `shared-resource-edit`

1. Read every `.tscn`: which nodes hold which `SubResource` or `.tres`/`.material`/`.res` file, and which have `resource_local_to_scene = true`.
2. Keep scenes that can exist twice: instanced two or more times, held in a `PackedScene` property, or named in a script that calls `instantiate(`. The third test is needed because a menu scene loaded once is not shared (a false alarm in the first version).
3. In that scene's script, follow `$Path`, `%Name`, an `@onready` name and a local `var m := …` to the node and property. Report `node.property.member = x` and `.set_…(`.
4. Say nothing when the file assigns that property from `duplicate()` or `.new()`.

## Failure cases

- **False alarm.** Set the rule to `off` in `architecture.json`. There is no per-line switch today; this design adds none.
- **Rule needs a file it cannot read.** A project with a linked `addons` folder made the first version throw. Use `Find-ProjectFiles`, not `EnumerateFiles`, for add-ons too.
- **A newer Godot adds a `ui_` action.** It would be reported as unknown until the list is updated. The new claim in `Test-EngineClaims.ps1` fails first, when the weekly canary tries that Godot.
- **Known misses and false alarms.** Missed: A call split over several lines; a path or action name that arrives as a parameter; a step inside a function that `_process` calls; a resource two levels deep reached through another variable. Reported although harmless: a save in a function that only the editor calls.
- **Windows and Linux** behave the same: the rules read text only.

## Tests

Each fixture has flagged and clean lines, in both languages where the rule reads both. The self-test compares the exact lines (`tests/Test-ArchitectureFixtures.ps1`).

| Fixture | Flagged lines | Clean lines include |
|---|---|---|
| `save-to-res` | 15 | read-only open, `user://`, a comment, a `@tool` file, and each harmless form of the editor guard above, in both languages |
| `unknown-input-action` | 6 | `ui_accept`, `add_action("late")`, a `has_action` guard, a call inside a string |
| `frame-dependent-step` | 12 | delta, a wrap, `just_pressed` as an `if` and as an early return, a fade under `if`, a counter, a step of zero, `_physics_process`, set-then-offset |
| `shared-resource-edit` | 4 | a scene used once, `duplicate()`, `resource_local_to_scene`, an instance shader parameter |

The `frame-dependent-step` fixture needs an `architecture.json` that turns `per-frame-lookup` and `per-frame-alloc` off, because its lines also trigger those.

## Proved so far

The prototype is `prototypes/06-architecture-rules/hyperdot.patch`. It holds the four rules (332 lines), the fixtures, the new claim and the new pin. It was run in a copy of the kit, on Linux only.

- `Test-ArchitectureFixtures.ps1` passes with the four new fixtures and the three fixture edits above: every flagged line found, no clean line reported. `Test-Structure.ps1`, `Test-EngineClaims.ps1` and `Test-PowerShellPatterns.ps1` pass too, so an old baseline still compares. With one name taken off the list, the new claim fails as it should.
- Kit: 99 projects (examples, benchmark games, older fixtures) and the templates. **One finding**, in `tests/doctor-fixture`, where the action is missing on purpose.
- Other people's code, 166 projects:

| Finding | First version | Patch |
|---|---|---|
| A demo writes `res://artifacts/….json` in `_ready` | 1, real | 1 |
| `circle_shape.radius = follow_radius` in a scene that is spawned many times | 1, real; harmless while every copy has the same radius | 1 |
| unslop-godot's own bad example | 2, planted on purpose: they show that the rule works, not that it is needed | 2 |
| A library's self-test under `examples/selftest/` | 5, false | 0 |
| `unknown-input-action`, `frame-dependent-step` | 0 | 0 |

**What this says about the stop rule below.** The first version met it: 5 false findings against 4 true, or against 2 if the planted ones are left out. The patch has no false ones, but only because `selftest/` was added after seeing this sample. The same sample cannot prove that change. So the evidence so far is that the rules are quiet, not that they are useful.

- Time on the project with the most code (25,569 lines): 0.8 s without the rules, 1.0 s with them, fastest of 6 on a shared machine.

Still open: the rules on games written by agents.

## Work plan

1. **S** `unknown-input-action`, its fixture, the two `project.godot` edits, the claim, docs.
2. **S** `save-to-res`, its fixture, docs.
3. **S** `frame-dependent-step`, its fixture, the `per-frame-lookup` edit, docs.
4. **M** `shared-resource-edit`, on its own.
5. **S** Run all four over the games of the next benchmark run and count true and false findings, planted ones left out. Do this before the first release that has the rules.

Each step updates the pin and leaves the kit green. Set a rule to `off` by default if step 5 shows more false than true findings for it, and drop it if it finds nothing there either.

## Open questions for the owner

1. Is `shared-resource-edit` worth 90 lines for a rare find? **Recommendation:** decide after step 5. The `patterns` skill already warns about it.
2. Should `unknown-input-action` be an error by default? It is almost never intended. **Recommendation:** keep it a warning, because no other rule starts as an error.
