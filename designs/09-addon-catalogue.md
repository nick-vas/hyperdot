# Add the tested add-ons to the catalogue, with a repeatable smoke test

Hyperdot's add-on page lists what was read, not what was run: none of its rows has been tried on Godot 4.8. This design
adds the add-ons that were tried on 4.8 in December 2026, with the faults they showed and a way around each. It points the
right skill at each one, corrects two old rows, closes a gap in the licence check, and adds a small script that repeats the
test on a pinned version. **It holds the final text of every row and skill line in the set**: designs 10, 11 and 12 point here.

## Decision

- **One new table** in `docs/addons.md`, "Checked on Godot 4.8", with a column for what was run. The old tables say
  "nothing was built or run", which would be false for these rows.
- **No entry in `ci/godot/addons-status.json`.** That file is only for add-ons `doctor` should warn about.
- **A few sentences per skill**, in 14 skills. `multiplayer` and `performance` are full, so their text goes in side files.
- **`doctor` warns about add-on code with no licence file and no entry**, also outside `addons/`. It says nothing today.
- **A smoke test**, `ci/godot/tools/Test-AddonSmoke.ps1`. It runs only when a person starts it. No schedule by default.
- **No row for** Pandora, QuestSystem and godot-autosim, and so no pin for them either.

Not done: no `hyperdot.ps1` command to install add-ons, no copies of add-ons in this repository, and no `doctor` warning for
the faults below (each depends on how a game uses the add-on).

## Today

| Fact | Where |
|---|---|
| The page says its rows were not run on 4.8, and that running third-party code "needs the owner's word" | `docs/addons.md:10-14` |
| Second pass: "Nothing was built or run" | `docs/addons.md:117-123` |
| Left out, with reasons, QuestSystem among them | `docs/addons.md:185` |
| An add-on should have "shipped a release this year"; alpha ones are "prototypes, not dependencies" | `.agents/skills/godot-addons/SKILL.md:15-18` |
| Every entry of the status list becomes a warning, unless `godotMax` still covers the project | `ci/godot/lib/Addons.ps1:511-546` |
| The canary opens an issue when an add-on in that list has a new commit, unless its status is `archived` | `ci/godot/tools/Update-AddonStatus.ps1:117-121` |
| That script lists release zips. It never extracts or runs one, so **no smoke test exists** | `ci/godot/tools/Update-AddonStatus.ps1:15-19`, `ci/godot/tools/Invoke-Canary.ps1:161-166` |
| A crashed import is repeated up to twice | `ci/godot/lib/Common.ps1:885`, `ci/godot/hyperdot.ps1:538` |
| An add-on folder without a licence file is skipped, and only `addons/` is read | `ci/godot/lib/Assets.ps1:269`, `:276` |
| A skill file of 16,384 bytes or more fails the check | `ci/godot/tools/Test-Skills.ps1:126` |

**What this means for the status list.** An entry for a good add-on would tell every game that uses it to remove it, and
would open an issue at each upstream commit. Keep the list as it is.

## The text for `docs/addons.md`

A new section before line 117, "More add-ons, from awesome-godot". Two rows break the kit's own rule for choosing an add-on
(SG Physics 2D, Sound Manager), and each says so.

````markdown
### Checked on Godot 4.8 (December 2026)

These were tried on Godot 4.8 for Linux, without a display; the column "Run on 4.8" says how far. "Tests" are the add-on's
own, run on its newest code in December 2026, which can be newer than the release named here. Looks, Windows, macOS, phones
and consoles were not checked.

| Add-on | Licence | Release (its date) | Godot | C# | Run on 4.8 | Use it for, and what to know |
|---|---|---|---|---|---|---|
| [Klotho](https://github.com/xpTURN/Klotho) | Apache-2.0 | 0.21.0 (2026-12-27) | 4.4+ .NET | C# only | Tests: 9,152 pass, 15 skipped. Hashes equal between Godot and plain .NET | Rollback, lockstep and prediction on fixed-point maths, with its own physics. Its samples pin .NET 8 and an older SDK: set `net10.0` and `Godot.NET.Sdk/4.8.0` |
| [Nebula](https://github.com/Heavenlode/Nebula) | MIT | 1.11.0 (2026-09-19) | 4.5 project | C# only | Tests: 432 pass, with a stand-in for IPv6, which the test system lacked | A server that owns the state and can hide single properties from a player. **The server opens an IPv6 socket**, so its system must support IPv6 (on Linux the file `/proc/net/if_inet6` exists; many containers have none). `StartServer()` only logs a failure: check `NetStarted`. Set the ignore pattern below. Its folder has no licence file: copy the repository's |
| [SG Physics 2D](https://gitlab.com/snopek-games/sg-physics-2d) | MIT | 1.0.0-alpha13 (2023-07-22) | 4.1+ | `Call` | Tests: 30 pass. 300 bodies, 300 ticks, twice: same result, 1.7 ms a tick | Fixed-point 2D physics that can be saved and run again. **Breaks the rule in `godot-addons`** (alpha, no release since 2023); listed because nothing else here gives GDScript such physics. Windows and Linux x86_64 only. Unzip it to `res://sg-physics-2d/`, not into `addons/`, set the ignore pattern below, and copy its repository's licence in. After loading a state, call `sync_to_physics_engine()` on every body |
| [LogicBlocks](https://github.com/chickensoft-games/LogicBlocks) | MIT | 6.2.3 (2026-10-28) | any (.NET) | NuGet | Tests: 191 pass. 2 million inputs in 0.94 s, no garbage | State machines in plain C# that draw themselves as a diagram |
| [SaveFileBuilder](https://github.com/chickensoft-games/SaveFileBuilder) | MIT | 2.1.0 (2026-12-28) | any (.NET) | NuGet | Tests: 220 pass. 24 forced kills left a whole file, though few can have hit a write | One save gathered from many classes. **Its own file writer has no checksum or backup and loads a damaged save as if it were right**: give it an `IStreamIO` that loads and saves through `SaveStore` |
| [Forge for Godot](https://github.com/gamesmiths-guild/forge-godot) | MIT | 0.5.0 (2026-10-18) | 4.7+ .NET | C# first | Tests: 1,436 pass, after `net10.0` and SDK 4.8.0 | Abilities, effects, attributes. Import twice and commit the `forge_tags.tres` it makes and `project.godot`: until then `smoke` fails with `Unrecognized UID`. Replays work; rollback needs a release after 0.5.0, which cannot save an entity. Its core comes from NuGet |
| [GdPlanningAI](https://github.com/WahahaYes/GdPlanningAI) | Apache-2.0 | 1.0.0 (2026-11-16) | 4.2+ | No | Tests: 70 pass (built from source). 200 agents planned in 101 ms | Goal-based planning (GOAP). The planner is Rust. The release zip has it built for Windows x86_64, Linux x86_64 (glibc 2.34 or newer) and macOS; **take the zip, not a clone**, or its scripts do not parse. Other platforms need `cargo build --release` |
| [YARD](https://github.com/elliotfontaine/yard-godot) | MIT | 1.3.2 (2026-11-09) | 4.7 project | `Registry.cs` | Tests: 336 run, none fail, 23 skipped. 4,000 entries load in 0.3 s | Table editor for Resources, looked up by a fixed name. **If one file is missing, `progress` stops below 1**: end the loading screen when no value in `status` is `THREAD_LOAD_IN_PROGRESS`. Its index is made when the editor plays the game and on export, so a headless test can read an old one: save the registry in the YARD tab after changing an entry elsewhere |
| [GLoot](https://github.com/peter-kish/gloot) | MIT | 3.0.2 (2026-07-05) | 4.7 project | No | Tests pass. 8,000 items: add 0.7 s, save 31 ms, load 122 ms | Inventories. **Never call its `deserialize` on a save file as it is.** It turns the saved text back into values the way `saves` forbids, and loads files the save names, so a save from another player is not safe. Save ids and counts and fill the bag again, or check first: only plain numbers, text, true/false, vectors and colours, and the item list and limits from the game. An item the game no longer has loads as an empty one, and `deserialize` still answers true. Its folder has no licence file: copy the repository's |
| [Asset Placer](https://github.com/levinzonr/godot-asset-placer) | MIT | 1.7.4 (2026-12-28) | 4.8 project | No | Tests: 97 pass | Placing and painting props in the editor. Exclude `addons/asset_placer/*` from every export preset, and do not let it update itself |
| [Road Generator](https://github.com/TheDuckCow/godot-road-generator) | MIT | 0.9.5 (2026-10-12) | 4.4 project | No | Tests: all 89 pass when GUT 9.7.1 does not count engine errors. **When it does, as the kit's `gut` runner does, 63 of 89 fail**, on messages the add-on also prints on older Godot | Roads with lanes. **Link the points before the road enters the tree**: 200 points took 1 s that way, 24 s on a live road. In the game's own GUT tests expect those messages (`assert_engine_error`). **Do not commit its plugin as enabled**: it leaks at the end of each import, and the kit then stops every command. Its classes work without the plugin |
| [PathMesh3D](https://github.com/iiMidknightii/PathMesh3D) | MIT | 1.8.0 (2026-12-16) | 4.3+ | `Call` | Loads. 400 paths in 0.26 s | Fences, rails and pipes along a path, with collision. Its zip has Windows, Linux and macOS files only. For phones and the web, save what `get_baked_mesh()` returns as a `.res` and ship that: it loads without the add-on |
| [Sky3D](https://github.com/TokisanGames/Sky3D) | MIT; CC BY 4.0 for two pictures | 2.1.0 (2026-05-19) | 4.5 project | No | 5,000 time changes in 0.15 s, no leaks | Day and night cycle. **Its Milky Way and star pictures (`assets/thirdparty/textures/milkyway/`, ESO/S. Brunier) need a credit players can see** and an `assets.json` entry of their own |
| [Sound Manager](https://github.com/nathanhoad/godot_sound_manager) | MIT | 2.6.2 (2024-04-18) | 4.x; newer code needs 4.6+ | `SoundManager.cs` | No tests of its own | Music and effects. **Breaks the rule in `godot-addons`** (no release since 2024); listed because its main branch is still worked on. **More than 8 sounds started in one frame: the rest are lost**, effects and interface sounds alike. At the start, for `SoundManager.sound_effects` and for `SoundManager.ui_sound_effects`, set `default_pool_size = 32` and call `increase_pool()` 24 times; the setting alone changes nothing. No positions, so not for 3D |
| [OpenXR Vendors](https://github.com/GodotVR/godot_openxr_vendors) | MIT; each vendor's loader has its own | 5.2.1 (2026-12-08) | 4.6+ | `Call` | Loads and registers its classes. **Not tried on a headset** | Quest, Pico and Android XR. One vendor per Android preset; exclude `addons/godotopenxrvendors/*` from Web presets. Its licences lie one folder down, where `doctor` does not look |
| [Rillwake](https://github.com/ZackieShan/Rillwake) | MIT | 0.2.0 (2026-12-27) | 4.8 project, Forward+ | No | Its checks all pass on a software renderer. **How it looks was not checked** | Water that flows, floods and dries, and that code can read. Very new. It needs compute shaders: nothing flows on the Compatibility renderer or with `--headless` |
| [godot-perfetto](https://github.com/KevinTCoughlin/godot-perfetto) | MIT | 0.4.0 (2026-12-21) | 4.4+ | `Call` | Its tests pass (built from source). A traced block costs 0.6 to 1.3 µs while recording | A game's own events in a Perfetto trace, recorded to a file on Windows, macOS, Linux and Android. No Web or iOS library. Exclude `addons/perfetto_trace/*` from release presets |
| [Discord Social SDK](https://github.com/thiagola92/discord-social-sdk) | MIT; Discord's SDK has its own terms | 6.0.0 (2026-12-16) | 4.4+ | `Call` | **Did not load**: its Linux library needs glibc 2.43, the test system has 2.39 | Friends, invites, presence. The 6.0.0 zip has libraries for Windows and Linux only. Look its classes up by name (`ClassDB.class_exists(&"DiscordClient")`), so that the game also runs without it |
| [XBOX-Godot-Sample](https://github.com/microsoft/XBOX-Godot-Sample) | MIT; the GDK has its own terms | 0.3.1 (2026-11-06) | 4.5+ | C# wrappers | **Not run**: Windows only, source only | Xbox services and PlayFab for Xbox **on PC**. Not a console port |

**Import messages.** The kit's `test` stops on any engine error during an import. Two of these add-ons always print some. In
the game's CI, let only those lines through:

```text
Nebula         HYPERDOT_IGNORE_ERRORS='DummyTextureE. were leaked at exit'
SG Physics 2D  HYPERDOT_IGNORE_ERRORS='Cannot find instance binding callbacks for class|p_image\.is_null\(\)'
```

**The first import.** PathMesh3D, SG Physics 2D, OpenXR Vendors and godot-perfetto can abort the first `--import` of a clean
project on Godot 4.8 (exit 134). An empty C# project does it too (3 of 5 imports). The second passes. The kit repeats a
crashed import; in your own scripts, run it again when the exit code is 128 or more.

**NuGet packages ship in the game.** LogicBlocks, SaveFileBuilder, Forge's core, and LiteNetLib and Newtonsoft.Json through
Klotho each need an `assets.json` entry with their licence text. No check finds them.
````

Changes to existing text:

| Line | New text |
|---|---|
| `:8` | "installed or run." becomes "installed or run that day." |
| `:10`, second sentence | "The tables below, except [Checked on Godot 4.8](#checked-on-godot-48-december-2026), were checked on 4.7 and not run on 4.8." |
| `:13` | "Of the listed add-ons the kit itself runs only GUT on 4.8." becomes "The kit itself runs only GUT on 4.8." |
| `:122` | "Nothing was built or run, so" becomes "Nothing was built or run unless its row says so, so" |
| `:129`, Input Helper | `v4.8.0 (2026-12-28)`, `project 4.8`, and "Device detection and rebinding. Overlaps what `input` teaches" |
| `:159`, godot-gdscript-toolkit | `4.8.0 (2026-12-13)`, and "`gdlint` and `gdformat --check` for the GDScript half, in CI. Run on 7,092 public scripts: it cannot read every valid one, and stops on the kit's own `net_sim.gd`" |
| `:185`, "QuestSystem (another GDScript quest manager)," | "QuestSystem (another GDScript quest manager; its setting for repeatable quests stops every quest from starting in 2.0.3; off by default), Pandora (1.0 alpha; creating 2,000 entries took 6.6 s, and YARD does the job), godot-autosim (quiet since April 2026)," |

## The text for the skills

`>>>` names the file under `.agents/skills/` and the place; line numbers are those of `964115a`. Start from the bottom of a
file that has two changes. A block "before" a heading or "at the end" gets an empty line on both sides.

````text
>>> godot-addons/SKILL.md | replace lines 8-9
The state of 25 popular add-ons on 2026-10-22, and of others that were tried on Godot 4.8, with the faults they showed:
`${CLAUDE_PLUGIN_ROOT}/docs/addons.md`. Library matching was measured on Godot 4.7.2.

>>> godot-addons/SKILL.md | replace lines 32-35
3. Exclude test and editor add-ons from every export preset (`addons/gut/*`, `addons/gdUnit4/*`,
   `addons/godot-git-plugin/*`, `addons/asset_placer/*`).
4. Add an `assets.json` entry for `addons/<name>/**` with its licence, so `credits` ships the notice (`asset-pipeline`);
   `doctor` prints the entry for code that has none. No licence file in the folder: copy the repository's in first. For
   an add-on of your own: `"source": "own", "licence": "own"`. A NuGet package needs an entry too, and no check finds it.

>>> multiplayer/SKILL.md | replace lines 112-113
  does no prediction, interpolation or input acknowledgement: build those on top, or use netfox, Klotho or Nebula
  (rollback-field.md, "Ready-made"). Resources and other objects cannot be synchronised.

>>> multiplayer/rollback-field.md | at the end
## Ready-made

Licences, versions, what was run and the faults of the last three: `${CLAUDE_PLUGIN_ROOT}/docs/addons.md`.

- **netfox** (MIT, GDScript; Netfox Sharp for C# is experimental; not tried by the kit): prediction and rollback on top of
  Godot's own multiplayer.
- **Klotho** (C#): rollback, lockstep and prediction with its own fixed-point physics and navigation. For a new game with
  more than two players or with physics under rollback; an existing simulation has to be rewritten on its types.
- **Nebula** (C#): a server that owns the state and can hide single values from a player. The server's system must support
  IPv6. `StartServer()` only logs a failure, so check `NetStarted` before saying that the server is ready.
- **SG Physics 2D** (GDScript, Windows and Linux, alpha): fixed-point bodies for your own rollback. After every load of a
  state call `sync_to_physics_engine()` on each body, or the re-run differs.

>>> determinism/SKILL.md | after line 129
- Klotho (Apache-2.0, C#) is a whole deterministic framework with fixed-point physics: through a short adapter
  `DeterminismCheck` runs on it (`${CLAUDE_PLUGIN_ROOT}/docs/determinism.md`, "Klotho"). Its `checkDistance: 6` is this
  SyncTest's `depth: 7`.

>>> progression/SKILL.md | before "## 3. Add up the path"
Abilities, effects and attributes in C#, for a game with dozens that stack: Forge for Godot (MIT; `godot-addons`). Commit the
`forge_tags.tres` it makes. Replays work; rollback needs a release after 0.5.0.

>>> patterns/SKILL.md | before "## Turns as named phases"
A flow of five or more states with rules on entering and leaving (menus, a match, a boss), or one that designers want as a
diagram: LogicBlocks (MIT, a NuGet package) writes it in plain C#, so xUnit tests it without Godot. Fewer states: an enum.

>>> saves/SKILL.md | before "## 4. Versions and migrations"
**A save split over many scenes:** SaveFileBuilder (MIT, a NuGet package) gathers the parts. Let `SaveStore` keep the file:
give it an `IStreamIO` of your own that loads and saves through `SaveStore`. Its own writer has no checksum, backup or
migrations, and loads a damaged save as if it were right.

>>> game-ai/SKILL.md | before "## 9. Prove it"
GdPlanningAI (Apache-2.0) plans goals (GOAP) for GDScript on Windows, Linux and macOS. Take its release zip: the source has
no built library. A C# game has `GoapPlanner` (section 4).

>>> game-data/SKILL.md | before "## 2. The traps of custom Resources"
Add-ons, with their faults in `godot-addons`: YARD is a table view over many `.tres` files that hold scenes, textures or
curves, each with a fixed name; it does not check ranges. GLoot gives a GDScript game inventories with weight, count and grid
limits; its item file can be a table in `data.json`. **Never pass a save file to GLoot's `deserialize` as it is**: it breaks
the rule in `saves` ("plain data only"). Save ids and counts, or check every value first.

>>> world/SKILL.md | before "## 6. Set dressing"
When `road_ribbon.gd` and `CSGPolygon3D` are not enough (`godot-addons`): Road Generator for lanes and traffic (link the points
before the road enters the tree; do not commit its plugin as enabled), PathMesh3D for a modelled piece repeated along a path
(desktop only: bake it for phones and the web), Asset Placer to paint props by hand (keep it out of exports).

>>> lighting/SKILL.md | before "## 8. Not in Godot 4.8"
Sky3D (`godot-addons`) is a ready sky with sun, moon, stars and clouds, for a game whose player watches the sky. Its Milky Way
and star pictures are CC BY 4.0: credit them. For a `shot`, `pause()` it and set `current_time`.

>>> game-audio/SKILL.md | before "## 4. Sound in space"
The Sound Manager add-on (2D only) loses sounds when more than 8 start in one frame: add players at the start
(`godot-addons`), and cap and cool down as above.

>>> performance/rendering.md | at the end
Named blocks of the game's own code on a timeline, beside the hitches `bench` found: the godot-perfetto add-on
(`godot-addons`). Mark systems, not single enemies; it has no Web or iOS library.

>>> xr/SKILL.md | replace lines 16-18
- [ ] Headsets and runtimes: standalone (Quest, Pico: an Android export with the OpenXR vendors plugin), a PC headset through
      a runtime such as SteamVR, or both. The Mobile renderer is the manual's recommendation for either; Forward+ runs, but
      the manual says it "isn't well optimized for XR right now".
- [ ] The vendors plugin (`godot-addons`): version 5.x needs Godot 4.6+. One vendor per Android preset, none in a Web preset,
      and keep each vendor's own licence. 5.0 renamed its classes (`OpenXRFbPassthroughExtensionWrapper` is now
      `OpenXRFbPassthroughExtension`), so test that the names you use exist.

>>> console-cert/SKILL.md | before "## 2. What fails (Xbox's own statistics, console share)"
**Xbox on PC only:** Microsoft's XBOX-Godot-Sample (`godot-addons`) for the Microsoft Store and Game Pass for PC. Source only,
Windows only, not tried by the kit. It is no way onto a console.
````

These two name files of designs 10, 11 and 12. Add each in the change that ships its files, and leave out a name that does not ship:

````text
>>> progression/SKILL.md | replace lines 43-45
- **Test with the strongest character too.** Over-geared players "were steamrolling through" a scenario; the hotfix
  raised every enemy's health. A headless balance test runs each encounter with the expected stats and the best possible
  ones, and fails below a floor time: `${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/balance/balance_sim.gd` (C#: `BalanceSim`)
  plays the game's own rules thousands of times with a bot and holds win rates and lengths to the bands in `balance.json`.

>>> docs/addons.md | after "Klotho each need an `assets.json` entry with their licence text. No check finds them."
**Scripts that join them to the kit's checks**, to copy from `ci/godot/templates/joins/`: `bag_save.gd` (GLoot: a save that
is checked before GLoot reads it, and the ids it had to leave out), `registry_loader.gd` (YARD: loading that always ends),
`sfx.gd` (Sound Manager: no lost effects), `road_builder.gd` (Road Generator, from a `Curve3D`), `fence_bake.gd` (PathMesh3D: the
mesh for phones and the web), `sky_clock.gd` (Sky3D: `--hour=` and the kit's wind), `SaveStoreIO.cs` (SaveFileBuilder on
`SaveStore`), `NebulaSoak.cs` (Nebula under `soak`), `Read-BenchTrace.ps1` (a godot-perfetto trace beside `bench`).
`ci/godot/templates/sync_test.gd` is the GDScript SyncTest that a game on SG Physics 2D needs.
````

## Design

### Files

| File | Change |
|---|---|
| `docs/addons.md`, 15 files under `.agents/skills/` | The text above |
| `ci/godot/lib/Assets.ps1`, `ci/godot/lib/Doctor.ps1:1396`, `docs/reference.md:320`, two tests | The licence gap: `licences.patch` |
| `ci/godot/addons-smoke.json` | New: the pins |
| `ci/godot/tools/Test-AddonSmoke.ps1` | New: the smoke test (98 lines in the prototype) |
| `tests/addon-smoke/<id>.gd` | New: one load script per add-on |
| `tests/Test-AddonSmokeTool.ps1` | New: self-test of the tool, with made-up add-ons |

### Licences

`doctor` offers an `assets.json` entry when an add-on folder has a licence file. I put 14 add-ons in one project and called
`Get-AddonLicenceGaps`: it offered 10 entries and **said nothing about GLoot, Nebula, SG Physics 2D and OpenXR Vendors**. The
first three ship no licence file in the folder a game copies. OpenXR Vendors keeps one per vendor, one level down.

`licences.patch` changes three things:

- A folder with code, no licence file and no `assets.json` rule is a gap with an empty `LicenceFile`.
- Besides `addons/`, every folder with a `.gdextension` is read. SG Physics 2D has to sit at `res://sg-physics-2d/`.
- The kit's own `hyperdot_report_pins` is left out by name. Its licence (MIT No Attribution) asks for no notice.

A game's own add-on cannot be told from someone else's, so the hint covers both, and one entry ends the warning for good:

```text
WARN addons/gloot has no licence file and no assets.json entry covers its code, so credits writes no notice for it
     Someone else's: copy the licence from its repository into addons/gloot/, then run doctor again for the entry.
     Your own: add {"path":"addons/gloot/**","source":"own","licence":"own"} to assets.json (godot-addons)
```

With the patch the same project gives all 14, and SG Physics 2D also where it has to sit. The patch needs `kit-fixes.patch` of
design 12 first, for the two lists of development-only add-ons.

Sky3D's other people's work is not found: `shaders/` and `assets/thirdparty/textures/moon/` are MIT by other authors, and
`assets/thirdparty/textures/milkyway/` is CC BY 4.0. Each needs its own entry. The same goes for NuGet packages: `credits` writes notices
for the .NET runtime only (`Credits.ps1:272`). A check for that is worth its own issue.

### The smoke test

```powershell
pwsh ci/godot/tools/Test-AddonSmoke.ps1 -Id sound-manager,yard [-Godot <path>] [-Source <folder>] [-TimeoutSec 60] [-Json]
```

A pin in `addons-smoke.json` (schema `hyperdot-addons-smoke/1`) is a tag with its commit, or a release file with its SHA-256:

```json
{ "id": "road-generator", "repo": "TheDuckCow/godot-road-generator", "ref": "0.9.5",
  "commit": "7cbefde04e57a84499c5d8ba636c9cb4fd7d22c0", "folder": "addons/road-generator", "plugin": "plugin.cfg",
  "knownFaults": [], "importFaults": { "leaks-when-its-plugin-is-on": "RID allocations of type .* were leaked at exit|Pages in use exist at exit in PagedAllocator" } }
```

**No pin without a reason.** The tool stops when a pin's repository has no row in `docs/addons.md` and the pin has no `"why"`.

For each add-on, `Test-Addon($Entry)` does this:

1. `Copy-PinnedAddon($Entry, $Game, $Temp)` downloads it and stops if the commit or the SHA-256 differs. Nothing has run yet.
2. It writes an empty project with the add-on, its autoloads, its plugin turned on, and `tests/addon-smoke/<id>.gd` as the main scene.
3. It imports with `Invoke-GodotRetried`, and counts the repeats. **An error line in the import fails the add-on**, by the same rule that
   stops the kit's own commands (`Get-GodotLogErrors`), unless `importFaults` names it.
4. It runs the scene with a time limit. The script prints `[smoke] ok <text>`, `[smoke] fail <text>`, `[smoke] fault <id>`, and
   `[smoke] done` last.
5. It deletes the temporary folder.

A run passes when `done` was printed, at least one `ok` came, no `fail` came, and every fault is a known one. **A known fault
that does not happen is reported in `fixedFaults`**, so the row can be corrected. It does not fail the run.

```json
{ "schema": "hyperdot-addons-smoke-check/1", "godot": "4.8.stable.official.6b1d9928d", "ok": true, "addons": [
  { "id": "road-generator", "ref": "0.9.5", "ok": true, "stage": "done", "importRetries": 0,
    "importFaults": ["leaks-when-its-plugin-is-on"], "importErrors": [], "checks": ["5 linked points make 4 pieces of road (4)"],
    "newFaults": [], "fixedFaults": [], "message": "1 check(s)" } ] }
```

`stage` is `fetch`, `import`, `run` or `done`. Exit code 0 or 1. Add the schema to `docs/json.md` after "The canary's
document" (line 1123).

A load script must use the add-on the way a game does. It also must not reuse a Resource path between two checks: the first
YARD script did, Godot answered from its cache, and the test called the fault fixed.

## Failure cases

| Case | What happens |
|---|---|
| No network, or the repository is gone | `stage: fetch`, with git's exit code. Exit 1 |
| The tag moved, or the file was replaced | "`v2.6.2` is now `<commit>`, not the pinned commit". Nothing runs |
| Import crashes once | Repeated and counted. Three crashes in a row fail |
| Import prints an error nobody named | `stage: import`, with the first five lines in `importErrors` |
| The script stops on an error | No `done` line: stopped at the limit, with the first five errors in `message` |
| The native library does not load (Discord) | The import prints an error. Give Discord no pin until a machine with glibc 2.43 runs this |
| Windows | Not run. Godot must be the `_console` build, or its output is lost |
| A new upstream version | Nothing changes until a person moves the pin and runs the test |

Third-party code runs with the rights of whoever starts it. On GitHub it may only run in a job with `contents: read`, no secret
and `persist-credentials: false`, like the canary's `try` job (`.github/workflows/canary.yml:28-36`).

## Tests

- `tests/Test-Addons.ps1` (in the patch): code without a licence file warns, in `addons/` and outside it; the kit's template, an
  add-on with its `own` entry, test and editor add-ons and a folder without code do not. `Test-AssetManifest.ps1` expected
  silence for one such add-on, and now expects the warning.
- `tests/Test-AddonSmokeTool.ps1`, with `-Source` and small zips made in a temporary folder: one that passes, one with a new
  fault, one whose known fault is gone, one that never prints `done`, one with no checks, one with a wrong SHA-256, one with an import
  error, a pin without a row, and two ids in one comma list. Needs Godot. It downloads nothing.
- Run it in `self-test.yml` next to `Test-NetSim.ps1` (line 612). Add a row to `docs/self-tests.md`, regenerate
  `docs/coverage.md` with `tests/Get-CoverageMap.ps1`, and name the tool in `AGENTS.md` beside `Update-AddonStatus.ps1`.
- `job-patterns.json`: the `measure` list has `docs/addons.md` already. Add `^tests/addon-smoke/` to the job that runs the test.
- `changelog.d/addons-checked-on-4-8.md`: `Added: ...` for the table and the tool. A second file, `Changed: ...`, for `doctor`.

## Proved so far

On Linux only, Godot 4.8, no display.

- **All the text above was pasted into one copy of the kit**, taken from this file by a script, with the files of the second block in
  place. `Test-VersionMentions.ps1`, `Test-Skills.ps1`, `Test-DocLinks.ps1` and `Test-Addons.ps1` pass there, and so do `Test-RepoHygiene.ps1`,
  `Test-ReadmeLists.ps1`, `Test-SkillFixtures.ps1` and `Test-PowerShellPatterns.ps1`. The fullest skill file is 16,381 bytes.
  The first four also pass with only the first two blocks pasted into `964115a`, without those files.
- **The licence patch**: `Test-Addons.ps1`, `Test-AssetManifest.ps1` and `Test-PowerShellPatterns.ps1` pass with it.
- **The tool** runs end to end in that copy, downloads included: all four pins pass, PathMesh3D after one repeated
  import. A comma list, an unknown id, a wrong commit, a wrong SHA-256, an import error without a name, a new fault, a fault that is
  gone and a pin without a row each did what the tables above say.
- **Road Generator under two GUT settings**: GUT 9.7.1 counts engine errors as failures by default: 26 of 89 pass. With
  `-gfailure_error_types=gut` all 89 pass, so every failure is a printed message. With its own old GUT 9.4 it is 83 of 89.
- **The Sound Manager workaround**, for effects and interface sounds: 30 sounds in one frame, 8 play as shipped, 30 with it.
- **The YARD workaround**: with 1 of 20 files missing, progress stops at 0.95 while `status` has nothing in progress.

Not proved: Windows and macOS, how anything looks, and the tool's self-test, which is not written. That Nebula needs IPv6 support but no
IPv6 address comes from reading its socket calls. The prototype is in `prototypes/09-addon-smoke/`.

## Work plan

1. **S** The licence patch, together with step 2 of design 12.
2. **S** The table, the corrected rows and the skill lines, in one change. The Klotho line needs the section of design 10 in
   `docs/determinism.md`. Run the four tests named above.
3. **M** The smoke tool, its self-test and four pins.
4. **M** Load scripts for GLoot, Sky3D and SG Physics 2D. C# add-ons need a build step first, so leave them out at the start.

Stop after step 2 if you do not want third-party code run from this repository. The first two steps stand on their own.

## Open questions for the owner

1. **May the smoke test run on GitHub?** `docs/addons.md` asks for your word. Recommended: yes, by hand only
   (`workflow_dispatch`), with no secrets. Add a monthly run later if it proves quiet.
2. **Is Pandora left out?** Its 138 tests pass, but it is alpha and YARD covers the need. Recommended: leave it out until 1.0.
3. **Report the faults upstream?** Recommended: yes, one issue each to Sound Manager, YARD and QuestSystem, after a search of their
   open issues, which was not possible here. That needs your go-ahead. GLoot is not contacted; that is decided.
