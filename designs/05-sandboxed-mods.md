# Design: a "sandboxed scripts" level for player-made mods

A game that wants script mods has one choice today: run them with full rights to the player's files, network and programs. This
design adds a level between data mods and full trust. Mod scripts run inside
[godot-sandbox](https://github.com/libriscv/godot-sandbox) and reach only what the game hands them. The kit supplies a small mod
loader that switches the restrictions on, and a test with hostile mods that the game keeps.

## Decision

| Part | Decision | Default |
|---|---|---|
| "Sandboxed scripts" level in the `modding` skill and `docs/modding.md` | Adopt | Off. A game asks for it; data mods stay the first advice |
| godot-sandbox (BSD-3-Clause, 0.62, Godot 4.4+) | Recommend as an add-on. The kit does not ship or download it | - |
| Mod loader template | Adopt, GDScript | **Restrictions on**, and a mod does not load if they are not |
| Hostile-mod test | Adopt, copied with the loader | Runs in the game's `gut` runner on every `test` |
| `.tres`, `.tscn` and packs from mods | Stay forbidden at this level | - |

The add-on's own default is restrictions **off**. In our test a script then ran operating-system commands. That is why the kit
supplies a loader and not only a link.

**What to promise players:** a mod cannot read their files, use the network or start programs, as far as we tested. **What not to
promise:** that a mod cannot crash the game. A mod can use up memory and crash the game even with every restriction on. We found no
independent security audit of the add-on.

## Today

- `.agents/skills/modding/SKILL.md:12-18` has three levels. Scripts have "Full rights: files, network, `OS.Execute`; Godot has no
  sandbox". Line 65 says the same of .NET. Both stay true.
- `.agents/skills/modding/SKILL.md:22-23` and `docs/modding.md:51-60` forbid Godot resources from mods, because a `.tres` runs
  any script inside it. The rule `untrusted-load` (`ci/godot/lib/Architecture.ps1:19`, `:373`) warns about it.
- `.agents/skills/modding/SKILL.md:78-79` asks for a "start without mods" mode. There is no code for it.
- `docs/addons.md:101` lists lua-gdextension for "Modding with sandboxed scripts", but the skill never mentions it.
- `doctor` already checks that a GDExtension has a library for each export (`Get-GdextensionProblems`,
  `ci/godot/lib/Addons.ps1:106`).

## Design

### Files

| File | Change |
|---|---|
| `ci/godot/templates/modding/sandboxed_mods.gd` | New: the loader, class `SandboxedMods` (about 240 lines) |
| `ci/godot/templates/modding/hostile_mods.gd` | New: the attacks and `HostileMods.run()` |
| `ci/godot/templates/modding/test_hostile_mods.gd` | New: the GUT test the game copies |
| `.agents/skills/modding/SKILL.md` | A row in the table, a section "Sandboxed scripts", two lines in "Prove it" |
| `docs/modding.md` | Sources, what was measured, what is not confirmed |
| `docs/addons.md` | A row for godot-sandbox beside lua-gdextension |
| `docs/usage.md:18` | Add the templates to the list of kit scripts that a missing `.gdignore` would export |

There is no new command, flag, runner or error code. The loader is game code, so it does not belong in the command line.

### The new row in the skill's table

| Level | What mods contain | Risk | Platforms |
|---|---|---|---|
| Sandboxed scripts | `.sgd` scripts (a GDScript dialect) run by godot-sandbox | Only what the game's API gives; a mod can use up memory and crash the game | Where the add-on has a library (below) |

**When to use it:** the game needs mods with their own logic (AI, abilities, rules), and players will share them. **When not:** if
numbers and tables are enough, use data mods. If mods need the engine itself, use full-rights scripts and say so to the player.

### A mod

A folder in `user://script_mods/` with `mod.json` and one script:

```json
{"id": "double_jump", "name": "Double jump", "version": "1.0", "api": 1, "entry": "double_jump.sgd"}
```

```gdscript
var api = {}

func mod_init(granted):
	api = granted
	api["log"].call("ready")

func _process(_delta):
	pass
```

The manifest is JSON because JSON can only hold data. The add-on's example uses `ConfigFile`, which can also build engine objects.

### The loader

```gdscript
class_name SandboxedMods extends Node

signal mod_loaded(id: String)
signal mod_failed(id: String, reason: String)

var api: Callable             # func(id) -> Dictionary: all that a mod may use
var allow_property: Callable  # func(id, object, property, is_write) -> bool; not set: all refused
var allow_method: Callable    # func(id, object, method) -> bool; not set: all refused
var started_safe: bool        # the last run ended while mods were loaded

static func is_available() -> bool
static func faults(mod: Node) -> int
func load_all() -> int
func load_mod(dir: String) -> Node
func load_source(id: String, source: String) -> Node
func get_mod(id: String) -> Node
func call_mod(id: String, method: StringName, arguments := []) -> Variant   # calls a mod's function and counts its time
func unload_all() -> void
func clear_crash() -> void
```

The order inside `load_source` is what makes it safe:

1. Refuse a bad or repeated id, a script over 256 KB, and every mod while `started_safe` is true.
2. Write a marker file, so a crash in the mod's first line is remembered.
3. Give the node an **empty** script. The sandbox now exists, and no mod code has run.
4. Turn restrictions on and set the limits. Read `restrictions` back: if it is not true, stop.
5. Only now set the mod's source. Its member variables run code at this point, already restricted.
6. Call `mod_init` with a read-only **copy** of the API, so the game's own dictionaries stay writable. Any refused call or timeout here means that the mod is not loaded.

```gdscript
mod.set("restrictions", true)
for limit: String in LIMITS:
	mod.set(limit, LIMITS[limit])
mod.call("set_resource_allowed_callback", func(_sandbox: Object, _path: String) -> bool: return false)
```

The loader finds the add-on's classes by name (`ClassDB`), so the game still compiles without the add-on. `load_all()` then loads
nothing and says why.

**Limits** in the template: 50 million instructions per call, 32 MB memory, 8,000 allocations, 100 object references and 16
coroutines. A mod cannot change them. A mod that is refused or times out 30 times is unloaded and named.

**Slow mods.** One call may run for about 50 ms before the instruction limit stops it, which is three frames at 60 FPS. So the
loader calls each mod's `_process` and `_physics_process` itself and measures them. A mod may take 2 ms a frame. What it takes
beyond that adds up, quick frames pay it back, and at 250 ms the mod is unloaded and named. The game calls a mod's other
functions through `call_mod`, so that their time counts too. Both numbers are constants in the template.

**Crash guard.** Limits do not stop every way to use up memory, so the loader plans for the crash. The marker is deleted on a normal
exit. If it is still there at the next start, `started_safe` is true and no mod loads. The game shows "Mods are off because the
game stopped unexpectedly" and calls `clear_crash()` when the player turns them on again.

### What the game exposes

Rules for the skill text:

- Give functions, not objects. `"spawn_coin": _spawn_coin.bind(id)` is safer than handing over the level.
- Treat every argument as hostile: check its type and range, cap its length, and cap how often a mod may call. The time limit
  counts the mod's own work, not the work it makes the game do.
- Copy arrays and dictionaries that a mod passes in (`duplicate(true)`) before you keep them. The mod can still change the original.
- If a mod must touch an object, grant that one with `add_allowed_object` and name each property in `allow_property`.
- Never add a function that opens a path, a URL or a class by a name the mod chose.
- Values in the API are a copy from the moment the mod loads. Hand out a value that changes as a function.
- Build a new API dictionary for each mod, and raise `API_VERSION` when you remove something.

### Exports

| Platform | Library in 0.62 | Size |
|---|---|---|
| Windows x86_64, x86_32, arm64 | Yes | 10-11 MB |
| Linux x86_64 | Yes | 13 MB |
| Linux arm64 | **No** | - |
| macOS universal | Yes | 16 MB |
| Android arm64, arm32, x86_64, x86_32 | Yes | 7-10 MB each |
| iOS arm64 | Yes | 8 MB |
| Web | Yes; whether it needs threads was not checked | 6 MB; the preset needs `variant/extensions_support` |
| Consoles | No | - |

Every export also carries the add-on's compiler, `gdscript.elf` (4 MB). Leave the add-on's `gut/` folder and editor scripts out of
the export. Store rules on downloaded code (iOS above all) were not checked; the skill should send the reader to them.

## Failure cases

| Case | What happens |
|---|---|
| Add-on missing, or no library for this platform | `load_all()` loads nothing and `mod_failed` says why. The hostile-mod test **fails**, so a game cannot lose the add-on unnoticed |
| An add-on update changes a property's name | Restrictions do not read back as true: no mod loads, and the test fails |
| A mod runs forever | The call is stopped at the instruction limit, about 50 ms on the test machine. In `_process` the mod is unloaded after about five such frames |
| A mod is slow in every frame, but under the limit | Unloaded as "too slow". One that took 40 ms a frame was gone in under a second |
| A mod uses up memory | The game can crash or hang. The next start is without mods |
| The game crashes for another reason, or the system kills it | The next start is also without mods. This false alarm is the safe side. On phones, delete the marker when the app goes to the background |
| Broken `mod.json`, missing or huge script, a path in `entry` | That mod is skipped and named; the others load |
| First import after adding the add-on | Godot 4.8 aborted (exit 134) all four times we tried, and the next import worked each time. `hyperdot test` already retries and passed |
| The add-on prints an engine error for each refusal | In the test they are expected and marked as handled. In play they show in the log beside the mod's fault |
| Multiplayer | Not covered. Mods can differ between players; keep the hash check of `SKILL.md:82` |

## Tests

**In the game** (`test_hostile_mods.gd`): `HostileMods.run(self, api)` loads 14 hostile mods through the same `load_source` that
players' mods take. They try to read, write and list files, start a program, read the environment, open a connection, create a node,
reach the scene, reach the scene tree, load a resource, lift their limits, change the API, run forever and fill their memory. It
returns the attacks that got through, and the ones that did not compile. Four choices keep it honest:

- It takes **the game's own API function**, so a mistake in what the game hands out is tested too. The game adds an attack for each
  function it exposes.
- An attack that does not compile tested nothing, so it fails the test. Otherwise an add-on update that changes the script dialect
  would turn attacks into "refused". All 14 compile on 0.62.
- A harmless mod must work first. Otherwise a loader that loads nothing would pass.
- No attack may quit the game. An early version had one, and with restrictions off it ended the test run with exit code 0.

The memory crash is not in the list, because it would take the test run down with it. The skill says so.

A second set of tests checks the loader: the API and its limits, the slow mod, and the start after a crash.

**In the kit** (`tests/Test-SandboxedMods.ps1`, `tests/sandbox-fixture/`): the GUT tests pass; then two negative controls, as
`tests/Test-NetSim.ps1` does. With the restrictions line removed, the test must fail. With the read-back check removed as well, it
must name the attacks. The add-on is downloaded at a pinned version and checksum, in a scheduled job and when these files change. Add:

- a row in `docs/self-tests.md`, a run of `tests/Get-CoverageMap.ps1`, a step in `.github/workflows/self-test.yml`
- `modding` in the templates pattern of `.github/scripts/job-patterns.json:36`
- a changelog fragment, `Added: a sandboxed level for script mods, with a mod loader and a hostile-mod test (modding).`

New lines for the skill's "Prove it" list: the hostile-mod test passes in the **exported** build's version of the add-on, and a
kill while mods are loaded makes the next start clean.

## Proved so far

A prototype (the three scripts are in `prototypes/05-sandboxed-mods/`) with the 0.62 release on Linux, Godot 4.8 standard. The tests
also pass on the .NET build:

| Run | Result |
|---|---|
| The GUT tests in a small game | 6 pass in about 2 s, through `hyperdot test`; `validate` and `architecture` pass too |
| All 14 attacks, restrictions on | All refused |
| The same, restrictions and read-back removed | The test fails and names 10 that got through, among them a file read, a file write and a started program. The other four are stopped by the resource rule, the read-only API and the limits |
| Only the restrictions line removed | No mod loads; the test fails |
| A game with five mods | The good one ran. One that kept trying a forbidden call was unloaded. Three broken ones were skipped with a reason |
| The game killed while mods were loaded | The next start loaded none |
| A slow mod and an endless one beside a quick one | Both unloaded in under a second; the quick one ran on in every frame |
| An allowed label | The mod could set its `text`; other properties and all methods were refused |
| Strict typing | The templates compile with untyped declarations as errors |

Earlier, separate from this prototype: the add-on's own example refused its 14 attacks, and 31 more scripts written for this review got
no file, network, program or scene access. Some of them did exhaust memory and crash or hang the game.

**Not proved.** An exported game on any platform (only a data pack was exported, and it held the compiler); every platform but
Linux x86_64; the .NET build beyond this one test, and a C# game calling the loader; many mods at once. One small object per test run
is not freed. Our attacks are not an audit.

## Work plan

S is up to a day, M a few days.

| Step | Size | Stop if |
|---|---|---|
| 1. `docs/modding.md` and `docs/addons.md`: what the add-on is, what was measured, its limits | S | - |
| 2. The three templates, the fixture, `Test-SandboxedMods.ps1` with both negative controls | M | The owner does not want CI to run a downloaded native library |
| 3. Export runs for Windows, Linux and Web with one mod | M | A platform's library does not load. Then the table says so |
| 4. The skill: row, section, "Prove it" lines, `ci/godot/tools/Test-Skills.ps1` passes | S | Step 3 fails on Windows |

The skill comes last, so agents are not told to use it before an exported game has run it. If an audit or a report shows that a
script can get out of the sandbox, take the level out of the skill until it is fixed.

**Not doing:** a C# version of the loader (a C# game can add the GDScript one as a node); mod dependencies and load order beyond the
folder name; the add-on's C++, Rust and Zig programs; unloading and reloading during play; a Workshop client.

## Open questions for the owner

Decided: the godot-sandbox maintainers are not contacted about the memory crash. This design names the limit and leaves out the details.

1. **May the kit's CI download and run this add-on?** `docs/addons.md:13` says that running third-party add-on code needs the
   owner's word. *Recommendation: yes, one pinned version with a checksum.* Without it the negative controls cannot run.
2. **Is a sandbox without an audit good enough to recommend?** *Recommendation: yes, with the two sentences under "What to promise
   players" in the skill.* The alternative today is full rights.
3. **Keep lua-gdextension as well?** *Recommendation: keep its row and point the skill to godot-sandbox.* It was not tested here, so
   the two were not compared.
