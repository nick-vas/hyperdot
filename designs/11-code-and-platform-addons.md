# Join eight code, netcode and platform add-ons to the kit

Design 09 gives these add-ons a row and a sentence. This one says when to use each instead of the kit's own code, how to install
it on Godot 4.8 and .NET 10, and how to put it under the kit's own checks. Six were built and run that way here. For Discord
and Xbox only the path without the service could run.

## Decision

| Add-on | Verdict | What joins it to the kit |
|---|---|---|
| Nebula | Row, skill text and a template | A start-up node, so `soak` can run the game |
| SG Physics 2D | Row and skill text | The GDScript `SyncTest` that `docs/cheetah.md:138` proposes (a page on the branch `claude/cheetah-comparison`, not on main) |
| LogicBlocks | Row and skill text | Plain xUnit tests; nothing to add |
| SaveFileBuilder | Row, skill text and a template | A small class that lets `SaveStore` keep the file. **Needs design 13** |
| Forge for Godot | Row and skill text | `Record` and `Verify` work today. **`SyncTest` needs a release after 0.5.0** |
| GdPlanningAI | Row and skill text | GUT tests of the plan |
| Discord Social SDK | Row only | An autoload that also runs without it (designed, half tested) |
| XBOX-Godot-Sample | Row and one line in `console-cert` | `IPlatformServices`, as for Steam (designed, compiled) |

- The two templates go in `ci/godot/templates/joins/`, the folder design 12 adds.
- The kit's own code stays the default everywhere. No add-on becomes a dependency of `examples/csharp`.
- Not done: no installer, no wrappers around whole add-ons, no new `test` runner, and no add-on messages in the kit's list of known
  noise (see "Shared rules").

## Shared rules

| Fact | Where |
|---|---|
| Any engine error during an import stops `test`. `HYPERDOT_IGNORE_ERRORS` (a regex) lets known lines through | `ci/godot/lib/Common.ps1:1217`, `docs/reference.md:132` |
| A crashed import is repeated up to twice. `Parameter "singleton" is null` is already known noise | `ci/godot/lib/Common.ps1:885-889`, `:941` |
| `doctor` compares each native library with each export preset and with this machine | `ci/godot/lib/Addons.ps1:106`, `:171` |
| `credits` adds notices for the .NET runtime, not for NuGet packages | `ci/godot/lib/Credits.ps1:272-275` |
| An add-on folder with no licence file is passed over in silence | `ci/godot/lib/Assets.ps1:276`, design 09 |

- **Set the ignore pattern in the game's CI, and keep it narrow.** The patterns below name the add-on's own message. They are
  not put in the kit's `$script:KnownNoise` (`Common.ps1:937`): there they would hide the same fault in every other game.
- **Godot 4.8 with C# often aborts an import (exit 134), with or without add-ons.** An empty C# project did so in 3 of 5
  imports. The kit's repeat handles it, so do not blame the add-on.
- **Each NuGet package needs its own `assets.json` entry**, with its licence text copied into the game:

```json
{ "path": "Game.csproj", "source": "https://www.nuget.org/packages/Chickensoft.LogicBlocks/6.2.3", "licence": "MIT",
  "copyright": "2026 Chickensoft", "licenceFile": "licences/LogicBlocks.txt" }
```

  `credits` was run with this entry and wrote its notice.

## Design

### Nebula 1.11.0 (a server that owns the state)

**What a game gets.** C# netcode where the server owns every value, clients send inputs, and a value can be hidden from some
players. It replaces `MultiplayerSynchronizer` and RPCs.

**When.** The kit teaches the same model and leaves prediction to you (`.agents/skills/multiplayer/SKILL.md:111-113`). Use
Nebula for a new C# game with a server. Keep Godot's own multiplayer for a small co-op game, a GDScript game or a web build.
Use rollback (`:131`) for fighting games.

**Install.**

1. Copy `addons/Nebula` and the repository's `LICENSE` into it. The folder ships none.
2. In the game's `.csproj`: SDK `Godot.NET.Sdk/4.8.0`, `net10.0`, and `<Import Project="addons/Nebula/Nebula.props" />`.
3. Add its `FodyWeavers.xml`, enable the plugin, and set `config/world/default_scene`.
4. The server's system must **support** IPv6 (on Linux the file `/proc/net/if_inet6` exists). Its socket is an IPv6 one that also takes
   IPv4. By its source an IPv6 address or connection is not needed; that was not run. Many containers have no support.
5. In CI: `HYPERDOT_IGNORE_ERRORS='DummyTextureE. were leaked at exit'`.

**The join.** Nebula reads its role from Godot's own arguments. `soak` passes its flags after `--`
(`.agents/skills/multiplayer/SKILL.md:168-171`), where Nebula does not look. This node connects them (short form; the whole
is `prototypes/11-code-and-platform-addons/nebula/SoakMain.cs`):

```csharp
if (_role == "server") Env.Instance.StartArgs["server"] = "";
NetRunner.Instance.OverridePort(int.Parse(args["--soak-port"]));
if (_role == "server")
{
    NetRunner.Instance.StartServer();
    if (!NetRunner.Instance.NetStarted) { GD.Print("[soak] fail the server could not open its port (Nebula needs IPv6 support)"); return; }
    await NetRunner.Instance.CreateWorld(new UUID(), GD.Load<PackedScene>(Env.Instance.InitialWorldScene));
    GD.Print("[soak] ready");
}
```

The `NetStarted` line matters. `StartServer` only logs a failure, so without the line the server prints "ready" with no open port.

**With the kit today.** With the pattern, `validate`, `architecture` and `smoke` pass. `soak` with 3 clients for 20 s passed:
every client saw 3 runners, and the server moved them exactly 450 steps in 5 s (30 ticks a second). Bad networks: the kit's
`NetSim` cannot reach Nebula's own connection. Use Nebula's `NEBULA_SIM_LATENCY_MS`, `_JITTER_MS`, `_LOSS_PCT` and `_SEED`. At
80 ms, 30 ms and 5% the server still made 450 steps, and a client saw 447 to 453. `doctor` fails a Web preset, rightly.

**Faults.** No IPv4-only mode. No library for Android or arm64 Linux, and `doctor` does not see that, because Nebula has no
`.gdextension` file. It brings LiteDB, FixedMathSharp and three Fody packages, each needing an entry. `plugin.cfg` says 1.10.0.
The server dies at SIGTERM without saving, so stop it with a file (`-StopByFile`).

### SG Physics 2D 1.0.0-alpha13 (fixed-point 2D physics)

**What a game gets.** Bodies and areas that move and collide in whole numbers, so they can be saved, loaded and run again.
Neither of Godot's engines can (`.agents/skills/determinism/SKILL.md:62-63`). There are no rigid bodies.

**When.** The kit's advice is your own circles and boxes in C# (`determinism/SKILL.md:64-65`). Keep that for C#. Choose SG for a
GDScript game with rollback that needs polygons or slopes.

**Install.** Unzip so that the folder is `res://sg-physics-2d/`, **not under `addons/`**: its icons are named by that path. Add the
licence from its repository. In CI set
`HYPERDOT_IGNORE_ERRORS='Cannot find instance binding callbacks for class|p_image\.is_null\(\)'`.

**The join.** `sync_test.gd` (the kit has only a C# `SyncTest`, `Determinism/Replay.cs:56`) asks a simulation for `save`,
`load_state` and `step`, and names the field that differs. For SG the part to get right is loading:

```gdscript
func load_state(s: Dictionary) -> void:
	vel = s.vel
	for i in bodies.size():
		bodies[i].fixed_position_x = s.pos[i][0]
		bodies[i].fixed_position_y = s.pos[i][1]
		bodies[i].sync_to_physics_engine()        # the engine keeps its own copy of the position
```

60 bodies, 600 ticks, one machine:

| Simulation | Depth 1 | Depth 7 |
|---|---|---|
| Correct, GDScript | Same, 0.5 s | Same, 1.8 s |
| Correct, C# through `IDeterministic` | Same, 1.6 s | Same, 5.1 s |
| Speed left out of the save | `tick 5: .pos[14][0]: 8138496, then 8060928` | Found at tick 1 |
| `sync_to_physics_engine()` left out | Found at tick 1 | Found at tick 1 |

C# is about three times slower, because every call goes by name. That is one more reason to keep it for GDScript.

**With the kit today.** With the pattern, `validate`, `architecture` and `smoke` pass; without it nothing runs. `doctor` fails
release presets for macOS, Android and the web. It says nothing about the missing licence until design 09's change, which also reads
folders outside `addons/`.

**Faults.** The release is from July 2023, for Windows and Linux x86_64 only; other platforms mean building it. Positions must
stay within ±30,000. A rebuild with newer bindings may end the messages; not tried.

### LogicBlocks 6.2.3 (state machines)

**What a game gets.** A state machine in plain C#: each state is a record that lists the inputs it accepts and ignores the
rest. It can draw itself as a diagram.

**When.** The kit says an enum and `switch` for a few states, a class per state for many (`.agents/skills/patterns/SKILL.md:40`).
Keep that. LogicBlocks pays off when a flow has five or more states with rules on entering and leaving (menus, a match, a
boss), or when designers want the diagram. For enemies choose the structure first (`game-ai/SKILL.md:18-25`).

**Install.** `<PackageReference Include="Chickensoft.LogicBlocks" Version="6.2.3" />` in the project with the rules, not the game
project. No plugin. Add its `assets.json` entry.

**The join.** Nothing is needed: it is plain .NET, so it is tested where the kit tests rules.

```csharp
public sealed record Playing : RunPhase, IGet<BallLost>, IGet<TogglePause>
{
    public Type On(in BallLost input) => --Get<RunFlow.Lives>().Left > 0 ? To<Serving>() : To<GameOver>();
    public Type On(in TogglePause input) => To<Paused>();
}
```

```csharp
var flow = new RunFlow(lives: 1);
flow.Start<RunPhase.Serving>();
flow.Input(new RunPhase.Launch());
flow.Input(new RunPhase.BallLost());
Assert.IsType<RunPhase.GameOver>(flow.State);
```

Nodes listen with `flow.Bind().OnOutput(...)` and show what happened. They never decide, as `patterns/SKILL.md:61-62` asks.

**With the kit today.** No command needs a change. The whole `Example.Core.Tests` suite, joins included, passes (636). It also ran
in a natively compiled (AOT) program, which matters for iOS (`saves/SKILL.md:31`).

**Faults.** Saving a machine needs two more packages and generated code; that was not tried. Simpler: save your own data, and
start the machine in the right state. Name the namespace something other than `Flow`: the kit's economy code has a type of that name.

### SaveFileBuilder 2.1.0 (one save from many parts)

**What a game gets.** Each part of the game hands over its own piece of the save, and one call writes them all.

**When.** `SaveStore` (`examples/csharp/src/Example.Core/Saves/SaveStore.cs:36`) already keeps the file safe: checksum, backup,
migrations. If one class can build the whole save, use it alone. Add SaveFileBuilder when many scenes own parts of the save.
**Never use its own file writer for a player's save.** In a test one digit was changed on disk, and it loaded the wrong
score as true.

**Install.** `<PackageReference Include="Chickensoft.SaveFileBuilder" Version="2.1.0" />`, its `assets.json` entry, and the
template `joins/SaveStoreIO.cs`.

**The join.** SaveFileBuilder makes the data, and `SaveStore` keeps the file:

```csharp
public Stream Read()
{
    LastLoad = store.Load();                       // checks, migrates, falls back to the backup
    if (LastLoad.Status != SaveStatus.Ok)
        throw new InvalidDataException($"{LastLoad.Status}: {string.Join("; ", LastLoad.Notes)}");
    return new MemoryStream(Encoding.UTF8.GetBytes(LastLoad.Data!.ToJsonString()));
}

public void Write(Stream data)
{
    LastLoad ??= store.Load();                     // the game may never have tried to load
    if (LastLoad is { Status: SaveStatus.Corrupt })
        throw new InvalidOperationException("The save on disk is damaged. Ask the player, then call SetDamagedSaveAside");
    store.Save((JsonObject)JsonNode.Parse(data)!, playTimeSeconds());   // throws over a newer save (design 13)
}
```

```csharp
var io = new SaveStoreIO(BreakoutSave.Open(path), () => playTime);
var file = new SaveFile(io, (IStreamSerializer)new JsonStreamSerializer(SaveJson.Default));
```

The cast is needed, or the constructor is ambiguous. Give it no compressor: `SaveStore` reads JSON. `SaveJson` is a
source-generated context (`saves/SKILL.md:30-33`). SaveFileBuilder wraps what `Write` throws: catch `SaveException` and look at its
`InnerException`.

**A damaged save.** Both copies are unreadable, so the game asks "Your save is damaged. Start a new game?". After a yes it calls
`io.SetDamagedSaveAside()`. That looks at the files again, renames them to `*.corrupt-<time>-<id>` and deletes nothing. It returns what is
there now: `Missing`, start a new game; `Ok`, load it after all; `TooNew`, ask for an update.

**With the kit today.** Tests that pass: a round trip with its backup; the golden saves v1, v2 and v3; a flipped bit loads the
backup; a damaged save stays until the player agrees, also when the game saves without loading first (that case needs the
`??=` line); a newer save is never overwritten. The last needs design 13: today `SaveStore.Save` (`SaveStore.cs:70`) does not look at
the version on disk, and without design 13 three of these tests fail. The class also works in an AOT program. The build then warns about
the library's reflection path (IL2026), which the generated context avoids.

**Faults.** No backup, checksum or migrations of its own. Its ready-made file helpers only write GZip.

### Forge for Godot 0.5.0 (abilities, effects, attributes)

**What a game gets.** Health, mana, damage over time, cooldowns, tags and abilities as data, with an editor for ability graphs.
The kit has nothing like it: `progression` is about rewards and difficulty.

**When.** For an RPG, MOBA or action game with dozens of effects that stack. For ten abilities, the kit's "Subclass Sandbox"
(`.agents/skills/patterns/SKILL.md:45`) is less to learn. C# only, Godot 4.7 or later.

**Install.**

1. Copy `addons/forge`. It has its licence. Its repository also has `THIRD-PARTY-NOTICES.md` **outside** that folder; copy it in.
2. Copy its `Directory.Build.props`, or add its one `<Import>` line to yours. Yours alone would hide it.
3. Set the game to `Godot.NET.Sdk/4.8.0` and `net10.0`. Do not copy its `global.json`, which names 4.7.2.
4. Enable the plugin and import twice. The first import creates `forge_tags.tres` and edits `project.godot`. **Commit both.**

**The join.** `ForgeSim` (36 lines, in the prototype) makes an entity an `IDeterministic`, so the kit can record and check it:

```csharp
void Tick() { entity.EffectsManager.UpdateEffects(dt); entity.Abilities.UpdateAbilities(dt); }

Assert.Null(DeterminismCheck.Verify(Sim(), DeterminismCheck.Record(Sim(), inputs)));   // 1,800 ticks
```

A random number from outside the inputs was caught. `SyncTest` must save and load an entity, which 0.5.0 cannot do. Built from
its main branch (commit `a30eece`), `SyncTest` passed at depths 1 and 7 over 1,800 ticks. So write "replays" in the skill, not
"rollback", until a release has it.

**With the kit today.** The add-on ran in a new project under the kit. **The first run fails**: `smoke` stops on
`Unrecognized UID`, because the tag file is seconds old. The second run passes, and so does a fresh checkout with both files
committed. `doctor` prints the `assets.json` entry, and with it `credits` writes the notice. The NuGet core needs its own entry.
The core also ran in an AOT program.

**Faults.** The author calls it work in progress. An exported game was not tried. Its main branch has a `DeterministicRandom`, as the
kit does (`Replay.cs:98`), so a later release will need an alias.

### GdPlanningAI 1.0.0 (characters that plan)

**What a game gets.** GOAP for GDScript: goals, actions with needs and effects, and a planner on other threads.

**When.** The kit's `GoapPlanner` (`examples/csharp/src/Example.Core/Ai/Goap.cs:27`) is C# and works everywhere C# does.
Use that in a C# game. Use GdPlanningAI in a GDScript game for Windows, Linux or macOS. First read when GOAP is worth it at
all (`game-ai/SKILL.md:22`, `:25`): most enemies need a state machine.

**Install.** Take the **release zip**, not the source archive. Copy `addons/GdPlanningAI`, enable the plugin, and commit the autoload
`GdPAIAutoload`. Add the `assets.json` entry that `doctor` prints (Apache-2.0).

| Export | Library in the zip | What to do |
|---|---|---|
| Windows and Linux x86_64 (glibc 2.34 or newer), macOS | Yes | Nothing |
| Linux arm64, Android, iOS, web | No | Build with `cargo` for that target and add a line to the `.gdextension`. Not tried. Otherwise choose another structure |

**The join.** Test the plan, not the walking (short form):

```gdscript
func test_draws_water_then_drinks() -> void:
	var agent := _agent(true)          # thirst 50, no water, a well in reach
	watch_signals(agent)
	agent.request_plan()
	assert_true(await wait_for_signal(agent.plan_delivered, 2.0))
	var got: Array = get_signal_parameters(agent, "plan_delivered")
	assert_eq(got[2].map(func(a: Action) -> String: return a.get_title()), ["DrawWater", "Drink"])
```

Also test that no plan comes when a step is missing. Both pass, in 4.2 ms and 0.7 ms.

**With the kit today.** `validate`, `architecture`, `gut` and `smoke` pass with no pattern. `doctor` fails release presets
for Android and the web, as it should. From a source archive, the import fails and `doctor` names the missing library.

**Faults.** An agent only warns, and never plans, when it has no `entity`, when the scene has no `GdPAIWorldNode`, or when that node
has no `blackboard_plan`. The tests above catch all three. Its class names (`Action`, `Goal`) are global and may clash with yours.

### Discord Social SDK 6.0.0 (designed, half tested)

**What a game gets.** "Playing: Floor 3" on the player's Discord profile. Also friends, invites, chat and voice, which this
design leaves out.

**When.** It is no replacement for Steam's presence (`.agents/skills/steam/SKILL.md:62-64`). Use it for games sold outside Steam, or beside it.

**Install.** Copy the add-on (92 MB) and create an application on Discord's developer portal. Read Discord's terms for the SDK: the MIT
licence covers the wrapper only. The zip also holds noise-suppression models, which `credits` cannot know about. Exclude
`addons/discord_social_sdk/*` from presets other than Windows and Linux.

**The join.** An autoload that finds the classes by name, so the script also parses where the add-on is missing:

```gdscript
func _ready() -> void:
	set_process(false)
	if APPLICATION_ID == 0 or not ClassDB.class_exists(&"DiscordClient"):
		print("Discord not used: ...")
		return
	_client = ClassDB.instantiate(&"DiscordClient")
	_client.set_application_id(APPLICATION_ID)
	set_process(true)

func _process(_delta: float) -> void:
	ClassDB.class_call_static(&"Discord", &"run_callbacks")
```

`set_presence(details, state)` fills a `DiscordActivity`, sends it with `update_rich_presence`, and skips repeats. From C#, call
the autoload by name next to `IPlatformServices.SetRichPresence`. Keep it apart from that interface: the keys there are Steam's.
Never put a player's address in the text (`anti-cheat/SKILL.md:75`).

**With the kit today.** Without the add-on, everything passes and the game runs. With it, this machine cannot load the library
(it needs glibc 2.43, 2.39 is here), and the import stops `test`. `HYPERDOT_IGNORE_ERRORS='discord_social_sdk'` lets it pass, but
**that also hides real faults in the add-on**. Better: run CI on a system that loads it. `doctor` fails release presets for
Android, macOS and the web.

**Not tested.** Anything after `instantiate`. The calls were checked against the add-on's own class documents only.

### XBOX-Godot-Sample 0.3.1 (designed, compiled)

**What a game gets.** Xbox sign-in, achievements, stats, presence and cloud saves for the Microsoft Store version **on PC**. It is no
way onto a console; those go through a porting partner (`.agents/skills/console-cert/SKILL.md:19-22`).

**When.** Only when the game will be sold in the Microsoft Store or on Game Pass for PC. It is a sample, not a product.

**Install (Windows only, not run).**

1. `winget install Microsoft.Gaming.GDK`, a title in Partner Center, a sandbox and a test account.
2. Clone with submodules and run `tools\package_addons.ps1`. There are no ready-made libraries.
3. Copy `addons/godot_gdk` without `src/` and `tests_support/`, and `addons/godot_gdk_csharp`.
4. In the C# add-on's project, set `Godot.NET.Sdk/4.8.0` and `net10.0`. It ships 4.7.1 and `net8.0`; its own tests stop at 4.7.1.

**The join.** The Steam pattern (`steam/SKILL.md:72-80`, `examples/csharp/game/Example.csproj:16-22`): build with `-p:Xbox=true`, else the
game knows nothing of Xbox. `XboxPlatform` implements `IPlatformServices` (`PlatformServices.cs:16`) over `LocalPlatform`. The local file stays the truth, and
Xbox gets a copy:

```csharp
public async Task<bool> SignInAsync()
{
    if (!Xbox.IsAvailable) { log("Xbox not used (the godot_gdk extension is not loaded)"); return false; }
    ...
    foreach (string id in catalog.Achievements.Where(local.IsAchievementUnlocked)) Send(id);   // earned while signed out
}
```

Xbox achievement ids are numbers, so the class takes a map from the game's names. Leaderboards and presence stay local in this version.

**With the kit today.** Both builds compile with no warnings, and the game runs on Linux with the local file. Keep `godot_gdk` out
of Linux and macOS jobs. With it there, the import stops `test`; without it, everything passes. `doctor` fails every
preset but Windows, and also Windows until the libraries are built.

**Not tested.** Everything that needs Windows, the GDK or an account.

## Failure cases

| Case | What happens |
|---|---|
| An ignore pattern is missing | `engine-errors` at the import. The message names `HYPERDOT_IGNORE_ERRORS` |
| The pattern is too wide | A real fault is hidden. The log still lists each ignored line |
| The server's system has no IPv6 support (Nebula) | `soak` fails with "the server could not open its port" |
| The save is damaged | `Write` throws and keeps the file until the game calls `SetDamagedSaveAside`, which renames it |
| The save is from a newer version | `SaveStore` throws (design 13) and keeps the file. The game asks for an update. There is no way to replace it from here |
| A native library is missing for a platform | `doctor` fails a release preset, except for Nebula, which it cannot see |
| Discord or Xbox is absent | One line in the log, and the game runs |
| Windows and macOS | None of this ran there |

## Tests

- `tests/Test-CsJoins.ps1`: copy `Example.Core` and its tests to a temporary folder, add the SaveFileBuilder package and
  `SaveStoreIO.cs`, and run the save tests. Then remove the `??=` line: the test that saves over a damaged file without loading it must
  fail.
- The same script compiles the Nebula node only if the owner allows the download of the add-on (question 2 of this file).
- `sync_test.gd`: a clean simulation, one with global `randf()`, and one with an unsaved value (found at depth 7 only), as
  `docs/cheetah.md:130-134` (same branch) measured. It needs no add-on.
- A row in `docs/self-tests.md`, the script in `self-test.yml` next to `Test-NetSim.ps1` (line 612), `docs/coverage.md` made again, and a
  `changelog.d/` file.
- `Test-Skills.ps1` after the skill lines. `multiplayer/SKILL.md` has 1 byte left under the limit, so its text goes in `rollback-field.md`.

The rows for `docs/addons.md` and the skill lines are in [design 09](09-addon-catalogue.md), the only place for them.

## Proved so far

All on one Linux x86_64 machine, Godot 4.8.0, .NET 10, no display.

- The kit's C# suite with the three NuGet joins and design 13's fix: 636 pass, 0 fail. The same three run in one AOT program of 3.9 MB.
- The kit's own `test` command ran on small games with Nebula, SG Physics 2D, Forge, GdPlanningAI, Discord and Xbox. Each passes under
  the conditions in its section.
- `soak` with Nebula: passes, passes on a bad network, and fails for the right reason without IPv6 support. **This machine has
  none**, so the passing runs used a small stand-in that turns the address into IPv4.
- `dotnet list package --vulnerable` found nothing for the packages of LogicBlocks, SaveFileBuilder, Forge and Nebula.

Not proved: any exported game, Windows, macOS, phones, two different machines giving the same SG or Forge result, and
everything listed as not tested for Discord and Xbox. The code is in `prototypes/11-code-and-platform-addons/`.

## Work plan

S is up to a day, M a few days.

1. **S** The rows and skill lines, with design 09.
2. **S** `sync_test.gd` with its test. It stands on its own.
3. **S** `joins/SaveStoreIO.cs` and `Test-CsJoins.ps1`, after design 13.
4. **S** `joins/NebulaSoak.cs`.
5. **M** Later, as its own issue: `credits` or `doctor` warns about a NuGet package with no `assets.json` entry.

Stop after step 2 if you want no code that depends on add-ons. Drop step 4 if your servers' systems have no IPv6 support.

## Open questions for the owner

1. **Ship templates that need an add-on?** Recommended: yes for these two. Each prevents a silent fault: a damaged save loaded as
   true, and a server that says "ready" with no open port.
2. **May a self-test download Nebula to compile its node?** Recommended: not now. Check it by hand when the pin moves.
3. **Report the faults upstream?** SG's messages, Nebula's leak and its swallowed error, and Forge's first run. Recommended: yes, one
   issue each. That needs your go-ahead.
4. **Will any Hyperdot game be sold in the Microsoft Store?** If not, keep Xbox at its row. Recommended: leave `XboxPlatform` out of the kit
   until someone can run it on Windows.
