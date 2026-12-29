# Join ten content, world and tool add-ons to the kit

Design 09 holds the rows and skill lines for these add-ons, ready to paste. This one says when to use each instead of the
kit's own template, how to install it, and which small script joins it to the kit's checks. All ten were put in one Godot 4.8
project and run under the kit's runners. That also found a fault in the kit's `validate`, which should be fixed first.

## Decision

| Add-on | Verdict |
|---|---|
| YARD, GLoot, Sound Manager, Road Generator, PathMesh3D, Sky3D | List them, with one small template each |
| godot-perfetto | List it, with a tool that reads its trace beside `bench` |
| Asset Placer | List it, and add it to the kit's two lists of development-only add-ons |
| OpenXR Vendors | List it |
| Rillwake | List it. Its solver is worth borrowing later for rivers and ripples, as a separate issue |

- **The templates go in a new folder, `ci/godot/templates/joins/`.** They are 1.1 to 1.5 KB each, but for `bag_save.gd` (5.7 KB) and `Read-BenchTrace.ps1` (3.0 KB). The scripts use the add-on's
  classes, so they only parse in a game that has it. `templates/addons/` is taken: it holds an add-on of the kit's own.
- **Fix `validate` first.** It fails correct shaders today (see "A fault in the kit").
- Not done: no wrapper around a whole add-on, no C# twins, no installer, no check in `doctor` for faults that depend on
  how a game uses an add-on.

## Today

| Fact | Where |
|---|---|
| `doctor` checks that each native library matches each export preset | `ci/godot/lib/Addons.ps1:106`, `:171` |
| It warns when a preset ships a test or editor add-on. The list has three names | `ci/godot/lib/Addons.ps1:476` |
| The same three names are left out of the licence check | `ci/godot/lib/Assets.ps1:267` |
| An add-on with no licence file at its top level is passed over in silence. Design 09 changes that | `ci/godot/lib/Assets.ps1:276` |
| Saves hold plain data only, because "players trade save files" | `.agents/skills/saves/SKILL.md:34-35` |
| `validate`, `architecture`, `art` and the sound report leave out `addons/`. The import does not | `ci/godot/lib/Architecture.ps1:279`, `ci/godot/lib/Art.ps1:16` |
| Any engine error during import stops `test`, whichever runner was asked for | `ci/godot/lib/Common.ps1:1217`, `docs/reference.md:132` |
| The install steps an agent follows | `.agents/skills/godot-addons/SKILL.md:26-36` |

### Installing any of them

1. Copy the released `addons/<name>/` folder, and the repository's licence into it if it has none (GLoot).
2. Run `--headless --import`. PathMesh3D, godot-perfetto and OpenXR Vendors can crash the first import of a clean project
   (exit 134); the second passed each time. The kit repeats it by itself.
3. Enable the plugin and commit `project.godot`. **Not Road Generator**: see its section.
4. Run `doctor -Json`, add the `assets.json` entries it prints, and the exclusions named below.

### A fault in the kit

`validate` compiles a copy of each shader that has no path (`ci/godot/tools/validate.gd:89-91`). Godot then looks for
`#include "water_waves.gdshaderinc"` in the project's root. So the kit's own water, foliage and cloud shaders fail
`validate` in any game that keeps them in a subfolder, with "Unknown character #35: '#'". `tests/Test-Water.ps1` copies
them to the root, so it does not see this. One line fixes it:

```gdscript
var fresh := Shader.new()
fresh.resource_path = path + ".validate"  # an #include "x.gdshaderinc" is looked for beside this path
```

In a copy of the kit this took the ten-add-on project from 28 of 29 to 34 of 34 (five files were added in between). A
shader with a real mistake in a subfolder still failed.

## Design

### YARD 1.3.2 (table editor for Resources)

**What a game gets.** One table over many `.tres` files, a fixed text name for each, and lookups by a property without
loading every file. A loading screen gets a progress value.

**When to use it.** For a handful of Resources, `game-data` sections 1 to 3 are enough. For numbers that designers edit in a
spreadsheet, use the kit's JSON tables and `data` runner (`game-data/SKILL.md:82`): YARD does not check ranges. Use YARD
when the entries hold scenes, textures or curves, which JSON cannot.

**Adopt.** Copy, enable, make a registry in the YARD tab, tick the properties to index. Commit the registry `.tres`.

**Join**: `registry_loader.gd`. If a file is missing, YARD's own `progress` never reaches 1. This ends anyway and names the
file:

```gdscript
var loader := RegistryLoader.new()
add_child(loader)
loader.progressed.connect(func(share: float) -> void: bar.value = share)
loader.finished.connect(func(resources: Dictionary, failed: Array[StringName]) -> void:
	for id in failed: push_error("Enemy %s did not load" % id)
	start_level(resources))
loader.start(load("res://data/enemies.tres"))
```

**The index can be old in tests.** It is rebuilt when the editor plays the game and on export
(`editor_only/editor_export_plugin.gd`), not when a `.tres` changes on disk. After I changed one enemy's level outside the
editor, `filter_by_value` still gave the old answer in a headless test. An exported pack gave the new one. So a game's
tests need this one, which failed as it should:

```gdscript
for id in registry.get_all_string_ids():
	var entry: Resource = registry.load_entry(id)
	assert_not_null(entry, "%s does not load" % id)
	for property in registry.get_indexed_properties():
		assert_has(registry.filter_by_value(property, entry.get_indexed(NodePath(property))), id, "save the registry in YARD")
```

**Kit checks.** `validate` covers the entries. `doctor` prints the licence entry, and in a GDScript game warns about
`Registry.cs` having no project: harmless. Export changes the registry file in the working folder, so do not commit that.

**Verdict.** List it, and ship the loader template.

### GLoot 3.0.2 (inventories)

**What a game gets.** Items from a JSON file, inventories with weight, count or grid limits, stacks, equipment slots, and
ready-made controls.

**When to use it.** The kit has no inventory. Choose GLoot for a grid or a weight limit in GDScript. For a plain list of
counts, a `Dictionary` in the save is less code. It has no C# interface.

**Adopt.** Copy, enable, and copy the repository's `LICENSE` into `addons/gloot/`.

**Join 1: the item list is a table the kit can check.** GLoot's JSON is an object keyed by id, which the `data` runner
reads (`ci/godot/lib/Data.ps1:84-88`). In `data.json`:

```json
{ "tables": { "items": { "file": "data/items.json", "id": "id", "fields": {
  "name": { "type": "string" }, "price": { "type": "int", "min": 0 },
  "max_stack_size": { "type": "int", "min": 1, "optional": true },
  "inherits": { "ref": "items", "optional": true, "acyclic": true } } } } }
```

A price of -5 failed the run, and so did a property not listed. Add `"extra": "allow"` to permit those. An item that gets a
required field through `inherits` still has to state it, or the field must be optional.

**Join 2: `bag_save.gd`, because GLoot trusts the save.** Its `deserialize` turns saved text back into values in the way `saves`
forbids, and loads files that the save names. Players trade save files, so **a game must never pass one to it unchecked**. The
template builds a new dictionary from what it has checked, and gives GLoot only that:

- A property is a number, text, true or false, a vector or a colour. Every other type is refused.
- The item list, the kinds of limit and the bag's name come from the game, never from the save. A picture must be a file of the game.
- An item that the game no longer has is left out and its id returned. GLoot alone keeps it as an empty item and answers `true`.

```gdscript
save["bag"] = BagSave.save(bag)                     # goes through JSON.stringify unchanged
var gone: Variant = BagSave.restore(bag, save["bag"])
if gone == null: load_backup()                      # broken, or a refused value: the bag is empty
elif not gone.is_empty(): refund(gone)              # ["old_sword"]
```

An equipment slot has the same problem: use `BagSave.restore_slot(slot, saved)`. `save` prints an error while you develop if
an item has a property that `restore` would refuse. Keep lists and dictionaries beside the bag, in the save's own JSON.

A stack of 7, an inherited weight, grid places and a `Vector2i` property came back the same through JSON text. 8,000 items with
one property each took 0.25 s to save and 0.29 s to restore, against 0.19 s for GLoot's own `deserialize`.

The other way needs no template: save ids and counts, and fill a new bag. It loses properties and grid places.

**Kit checks.** `doctor` says nothing about the missing licence file until design 09's licence patch is in. Large bags: adding
8,000 items took 0.7 s, so fill them behind a loading screen.

**Verdict.** List it with the warning, and ship the save template with it.

### Asset Placer 1.7.4 (placing props in the editor)

**What a game gets.** A palette of scenes to click, paint and scatter into a level. Editor only.

**When to use it.** By hand and by eye: a hero area, a street. For large areas use a seeded generator
(`world/SKILL.md:104`), because the same seed gives the same dressing and a level can be made again.

**Adopt.** Copy, enable, and **exclude `addons/asset_placer/*` from every preset**. A project exported without it ran. Its
settings are kept per user (`user://`), so two people do not share them. It can update itself: do not let it, or the
committed version drifts. On the first import with other add-ons it printed script errors; the next import was clean.

**Join.** Placed props are ordinary scene instances, with one piece of metadata. So the kit's checks see them. Put what
matters in a group and name it in `placement.json` (`game-data/SKILL.md:137`), so a prop floating or stuck in a wall
fails the run. I did not run Asset Placer's tools: they need an editor window.

**What must change in the kit.** `doctor` does not notice when a preset ships it, and asks for a credits entry it does not
need. Add the name to both lists:

```powershell
$devOnly = 'addons/gut', 'addons/gdUnit4', 'addons/godot-git-plugin', 'addons/asset_placer'     # Addons.ps1:476
$script:DevOnlyAddons = @('gut', 'gdUnit4', 'godot-git-plugin', 'asset_placer')                 # Assets.ps1:267
```

In a copy of the kit, `doctor` then warned for each preset that shipped it, and stopped asking for the entry. The
sentence for `godot-addons` is in design 09.

**Many props.** Every click is a node. Its MultiMesh mode draws many copies as one, but a script cannot then address a
single prop. Measure with `bench` before choosing.

**Verdict.** List it, and add it to the two lists. No template.

### PathMesh3D 1.8.0 (a mesh repeated along a path)

**What a game gets.** Fences, rails, pipes and cables that follow a `Path3D`: a repeated mesh, a swept profile, or repeated
scenes, with collision.

**When to use it.** A flat road or river: the kit's `RoadRibbon` (`ci/godot/templates/world/road_ribbon.gd:14`). A plain
sweep: Godot's `CSGPolygon3D`, baked (`world/SKILL.md:89`). PathMesh3D is for a modelled piece that repeats and bends.

**Adopt.** Desktop only: it has no Android, iOS or Web library, and `doctor` fails those presets. The way round is to use
it as an authoring tool and **ship the baked mesh**. Then exclude `addons/PathMesh3D/*` and the source scene everywhere.

**Join**: `fence_bake.gd`, run in CI or by hand:

```bash
godot --headless --path . --script res://tools/fence_bake.gd -- res://levels/fence_source.tscn res://levels/fence.res
```

It loads the scene, waits for the mesh, saves what `get_baked_mesh()` returns, and exits 1 when there is no mesh. Its core:

```gdscript
var found := root.find_children("*", "PathMesh3D", true, false)
var mesh: Mesh = found[0].call(&"get_baked_mesh")
if mesh == null or mesh.get_surface_count() == 0:
	return _stop("%s gave an empty mesh" % args[0])
if ResourceSaver.save(mesh, args[1]) != OK:
	return _stop("could not write %s" % args[1])
```

A 348-triangle fence saved this way loaded in a project **without** the add-on and gave a collision shape. A fence that
must change while the game runs needs the library, so it is desktop only.

**Kit checks.** On a machine without the library `validate` still passes the source scene, because Godot puts a stand-in
node there. The bake script is what fails then. Cost: 400 paths built in 0.26 s; changing all 400 took 1.7 s, so do not animate them.

**Verdict.** List it, and ship the bake template.

### Road Generator 0.9.5 (roads with lanes)

**What a game gets.** Roads with lanes, shoulders and markings, joins between roads, and lane curves that traffic can
follow.

**When to use it.** `RoadRibbon` for a road that is only seen and driven on: 2.2 km took 6 ms to build. Road Generator when
the game needs lanes, traffic or changing widths: a road of the same length took 120 ms.

**Adopt.** Copy it, but **leave its plugin disabled in the committed `project.godot`**. With it enabled, every import ends
with "RID allocations ... were leaked at exit", and the kit then stops every command that imports ("Import produced errors";
seen with `test` and `bench`). Its classes work without the plugin. Enable it while editing roads; do not commit that line. Excluding the message
with `HYPERDOT_IGNORE_ERRORS` also worked, but hides the same leak in the game's own code.

**Join**: `road_builder.gd` builds a road from the same `Curve3D` that `RoadRibbon` takes. It links the points before the
road enters the tree, which is the fast way:

```gdscript
var road := RoadBuilder.along($Path3D.curve, 12.0, 2)   # a point every 12 m, one lane each way
add_child(road)
await get_tree().process_frame                          # it builds at the end of the frame
```

| Road | Points | Time to build |
|---|---|---|
| 0.7 km | 62 | 29 ms |
| 2.2 km | 186 | 120 ms |
| 4.4 km | 364 | 288 ms |

Linking 200 points on a live road took 24 s. Build before play, not while driving.

**Test.** Cast a ray down every 5 m along the curve and check that it hits within 0.5 m. This passed on a hilly, winding
330 m road, so there is collision and no gap. Lanes and traffic were not tried.

**The add-on under the kit's GUT.** It logs engine errors while it works, and GUT 9.7.1 counts those as failures: 63 of its own 89
tests fail so, and none when GUT is told not to count them. The template's test passes with GUT's defaults. A
game's test that changes a live road needs `assert_engine_error`.

**Kit checks.** `doctor` prints the licence entry. `art` and `architecture` skip the folder.

**Verdict.** List it with the plugin warning, and ship the builder template.

### Sky3D 2.1.0 (day and night)

**What a game gets.** A sky with sun, moon, stars, clouds and fog, driven by a clock, date and place.

**When to use it.** The kit's recipe turns one light along curves (`lighting/SKILL.md:122-133`), and has clouds with
shadows (`lighting/atmosphere.md:55`). That is enough for a fixed hour or a simple cycle, and it is smaller. Sky3D fits when
the player watches the sky: moon phases, stars, true sun paths.

**Adopt.** Copy, enable, add a `Sky3D` node. Remove the scene's own `WorldEnvironment` and sun.

**Join**: `sky_clock.gd`, a child of the Sky3D node, does three things the kit's checks need.

```gdscript
func _ready() -> void:
	if not sky.is_node_ready():
		await sky.ready                 # Sky3D's own _ready starts its clock, after this one
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--hour="):
			sky.pause()
			sky.current_time = argument.trim_prefix("--hour=").to_float()
	Performance.add_custom_monitor(&"sky/hour", func() -> float: return snappedf(sky.current_time, 0.01))
```

```bash
pwsh ./ci/godot/hyperdot.ps1 shot -Scene res://levels/town.tscn -GameArgs '--hour=18.2' -Expect 'monitor:sky/hour=18.2'
```

My first version lacked the `await`. The kit's `-Expect` caught it: "read 15.37, not 12". With it, the right hour passed
and a wrong one failed. It also gives Sky3D the kit's wind. **The two use opposite senses**: `wind.gd:13` says where the wind
blows to, Sky3D where it comes from, so the template adds 180 degrees.

**Licence.** Its Milky Way and star pictures are **CC BY 4.0** (ESO/S. Brunier) and need a
visible credit. `doctor` offers the MIT entry only. The game needs one more for
`addons/sky_3d/assets/thirdparty/textures/milkyway/**` with licence `CC-BY-4.0`, and MIT ones for `shaders/**` and `textures/moon/**`.

**Test.** `shot` at four hours. Pictures at 12:00 and 18:12 on a software renderer showed a blue and a red sky. Speed and
looks on a graphics card were not checked.

**Verdict.** List it with the credit, and ship the clock template.

### Sound Manager 2.6.2 (music and effects)

**What a game gets.** Calls from anywhere for music with a cross-fade, effects, ambience and interface sounds, and volume
per kind.

**When to use it.** Small and 2D games. It plays without a position, so for 3D use the kit's footsteps, soundscape and
`VoiceLimiter` (`game-audio/SKILL.md:103-104`). The released version is from April 2024. Newer code
for Godot 4.6 is on its main branch, not released: pin the tag.

**Adopt.** Copy, enable (this adds the autoload), and use the kit's five buses (`game-audio/SKILL.md:18`). It finds
Music, SFX and UI by name, but sends ambience to **SFX** until told otherwise.

**Join**: `sfx.gd`, an autoload after SoundManager. A sound starts at the end of the frame, and the add-on takes back players
that have not started yet, so more than 8 in a frame replace each other. The template adds a player first:

```gdscript
if pool.available_players.is_empty():
	var player := AudioStreamPlayer.new()
	pool.add_child(player)
	player.finished.connect(pool.mark_player_as_available.bind(player))
	pool.available_players.append(player)
return SoundManager.play_sound(sound, bus)
```

Before that, it skips the same sound within 50 ms and stops at 32 at once, as `game-audio/SKILL.md:110-111` asks. It also
points ambience at the Ambience bus.

**Measured.** 30 different sounds in one frame: 30 play, against 8 without it. The same sound twice: one plays. Afterwards
the pool is back to 8. A game that copies the template does not need the workaround in design 09's row.

**Interface sounds** (`play_ui_sound`) have a pool of their own with the same limit: 30 in one frame, 8 play. The template does not
touch it. Play them with `Sfx.play(sound, "UI")`, or, if they must also sound while the game is paused, add players to
`ui_sound_effects` as the row says.

**Kit checks.** `audio-on-master` reads the game's own code, not the add-on, so check with `audio -Mix`. In a GDScript
game `doctor` warns about `SoundManager.cs`: harmless.

**Verdict.** List it, and ship the template.

### OpenXR Vendors 5.2.1 (headset features)

**What a game gets.** Android exports for Quest, Pico and other headsets, and their own features: passthrough, hand meshes,
scene scans, body and face tracking.

**When to use it.** Always for a standalone headset. Not for a PC headset game, unless it uses a vendor's feature. The `xr`
skill already names it (`xr/SKILL.md:16`); it overlaps nothing in the kit.

**Adopt.** Godot 4.6 or later. Copy all of it (50 MB) and install Godot's Android build template. Turn on one vendor per
Android preset, never two. Exclude `addons/godotopenxrvendors/*` from Web presets: `doctor` fails them otherwise. Keep each vendor's
licence, which lies one folder down where `doctor` does not look.

**Join.** The kit's rig needs no change. With the plugin loaded and no headset, `xr_rig.gd` still started in `Mode.FLAT`.
Ask Godot's own XR interface first, so the script also runs without the library. For the room behind the game:

```gdscript
## False with no headset, on a PC runtime without it, and in tests: keep the drawn sky then.
static func start_passthrough(viewport: Viewport, environment: Environment) -> bool:
	var xr := XRServer.primary_interface
	if xr == null or XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND not in xr.get_supported_environment_blend_modes():
		return false
	viewport.transparent_bg = true
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0, 0, 0, 0)
	xr.environment_blend_mode = XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND
	return true
```

Version 5.0 renamed its classes: `OpenXRFbPassthroughExtensionWrapper` is now `OpenXRFbPassthroughExtension`. Code from
older guides that asks `ClassDB.class_exists` finds nothing and says nothing. So test for the names a game uses:

```gdscript
assert_true(ClassDB.class_exists(&"OpenXRFbPassthroughExtension"))
```

**Test.** The kit's rig tests as they are (`xr/SKILL.md:48`), and a playtest list for the rest. **No headset and no Android
export was tried.** The function follows the add-on's manual; only its `false` answer was seen.

**Verdict.** List it. No template.

### godot-perfetto 0.4.0 (what the game did inside a slow frame)

**What a game gets.** Its own named blocks on a timeline, next to the engine's frames. `bench` says that a frame was slow;
this says what the game was doing then.

**When to use it.** After `bench` reports hitches that Godot's profiler does not explain, or on a phone. For the engine's
own C++ time, a custom build is still needed (`performance/SKILL.md:171`).

**Adopt.** Copy, enable (adds the `Trace` autoload, which also marks frames), and exclude `addons/perfetto_trace/*` from
release presets. There is no iOS or Web library. The autoload does nothing where the library is missing, so calls through
`Trace` may stay in the code. I built the library from source, because the released zip was out of reach.

**Join**: `Read-BenchTrace.ps1`. A traced block, a `bench` run and the reader:

```gdscript
Trace.begin("enemies")
update_enemies()
Trace.end()
```

```powershell
pwsh ./ci/godot/hyperdot.ps1 bench -Scene res://levels/town.tscn -GameArgs '--perfetto-trace=C:/traces/run.perfetto-trace'
pwsh ./tools/Read-BenchTrace.ps1 -Bench bench-results/bench.json -Trace C:/traces/run.perfetto-trace -TraceProcessor <path>
```

```text
10 of 10 hitches found in the trace, which started 3.004 s earlier
t=0.086 s, 58.49 ms: enemies 58.2
t=0.932 s, 55.06 ms: loot 54.0
```

`bench` counts from the end of its warm-up (`ci/godot/tools/bench.gd:241`) and the trace from the game's start, so the
script finds the offset by matching the hitches. I tried it on ten irregular hitches with two causes: all ten had the cause
the game had printed. With evenly spaced hitches several offsets fit, so it takes the last one, where `bench` ends.

It needs Google's `trace_processor_shell`. The add-on's `scripts/fetch_tools.sh` downloads it and checks its SHA-256. Run
by a coding agent, that program prints Markdown unless told `--format csv`; the script does so.

**Kit checks.** `doctor` fails Web presets that include it. A traced block costs 0.6 to 1.3 µs while recording, so mark
systems, not single enemies.

**Verdict.** List it, and ship the script. Its line goes in `performance/rendering.md`: the skill file has 2 bytes left.

### Rillwake 0.2.0 (water that flows)

**What a game gets.** Shallow water simulated on a grid: it runs down slopes, dries and floods, goes round obstacles, and
gives depth and current anywhere. For a river, a flooding room or a boat race. MIT, released in December 2026.

**When to use it.** For sea and lakes, the kit's `WaterWaves` is far cheaper and runs on every renderer. The kit has no
answer for "Rivers" and "Ripples from things entering": it lists both as recipes nobody has run
(`godot-shaders-vfx/water.md:88-89`). Rillwake does both. It needs compute shaders, so no Compatibility renderer, and
its author ran it on Forward+ only.

**On 4.8.** It imports and compiles. Its own checks all pass on a software renderer: still water stays still, no water is
lost when a dam breaks (error 6e-9), and a wave travels at 0.626 m/s where theory says 0.626. **How it looks was not
tested**, nor its speed on a graphics card.

**Join.** A node that `extends WaterWaves` and answers `height_at` from the simulation. The kit's `buoyancy.gd:33` then
floats a body on it unchanged:

```gdscript
func height_at(x: float, z: float) -> float:
	if not solver.is_running():
		return super.height_at(x, z)          # Compatibility and --headless: the kit's own waves
	_sample.read(water, bed, cells, cell, Vector2(x - origin.x, z - origin.z))
	return origin.y + _sample.surface_y
```

A one-metre box rose with the wave (water from 1.00 to 1.28 m), stayed upright and drifted with the 0.8 m/s current. The box
does not push the water back; the solver has inputs for that, not joined here.

**Worth borrowing**, with its notice, as `ci/godot/templates/water/flow.*`:

- `shallow_water.glsl` and its small driver: the river and the ripples in one.
- The reading of height and current between cells that leaves dry banks out (`regatta_sample.gd`).
- Its style of test: water kept, still water still, wave speed against theory. No picture is needed for these.

**What it costs.** It copies the whole grid back from the graphics card each tick. On the software renderer a tick took
0.4 ms at 64 by 32 cells, 1.2 ms at 128 by 64 and 3.0 ms at 256 by 128. Those are processor times. On a graphics card the
copy may stall the frame: measure that before building on it.

**Kit checks.** `doctor` prints the licence entry. It has no plugin to enable. A headless `test` run gets the fallback, so
flow itself needs a run with a display, as `tests/Test-Water.ps1` already has in `self-test.yml:879-883`.

**Verdict.** List it as "very new". Borrowing is a separate issue, size L, after someone has seen it on a real card.

## Failure cases

| Case | What happens |
|---|---|
| A game copies a template without its add-on | The script does not parse, and `validate` names the missing class. The first comment line names the add-on |
| An add-on changes the parts a template touches (`sfx.gd` uses the pool's own lists) | The smoke test of design 09 fails when a person moves the pin |
| A traded or edited save holds a value of a refused type | `restore` returns `null` and leaves the bag empty. The game loads its backup |
| A game calls GLoot's own `deserialize` on a save | Nothing stops it. The row and the `game-data` line say not to |
| Road Generator's plugin gets enabled and committed | Every kit command that imports stops with "Import produced errors" |
| YARD's index is old in a test run | The test above fails and says what to do |
| `--hour=` on a scene without the clock template | `shot -Expect` fails: there is no such monitor |
| No `frame` marks in a trace | The script stops and asks whether the `Trace` autoload is there |
| The native library is not in a test pack | `--export-pack` does not copy libraries. A pack started by the editor prints errors for them; a full export puts them beside the game |

## Tests

- `.github/workflows/self-test.yml:589-600` ("validate compiles every shader"): add a good shader in a subfolder with a
  relative include. Its two shaders are both in the root today.
- `tests/Test-Addons.ps1`: a preset that ships `addons/asset_placer` warns, one that excludes it does not, and no licence
  entry is asked for.
- The templates need their add-ons, so they are tested in design 09's `Test-AddonSmoke.ps1`, never in the normal self-test.
  Each load script in `tests/addon-smoke/` copies the template and repeats its test from `prototypes/12-content-and-world/test/test_joins.gd`.
- `Read-BenchTrace.ps1`: the matching of hitches goes in a function that takes two lists, tested without a trace.
- `Test-Skills.ps1` after the skill lines. Add the folder to `AGENTS.md:16` and one file in `changelog.d/`.

## Proved so far

On Godot 4.8 for Linux, with the released versions, all ten in one project:

- 15 GUT tests over the joins pass, run by the kit's `test`. Five of them are about what `bag_save.gd` refuses, and all five fail
  with a version that only looks for missing items. `architecture` and `data` pass, and `validate` passes with the
  fix. `architecture` warns about a lookup each frame in two templates; keep the node in a variable when they are written.
- The three changed lines apply to the current branch (`kit-fixes.patch`) and were run in a copy. Nothing in the
  repository was changed.
- An exported pack with four of the add-ons left out ran, with the baked fence and a fresh YARD index.
- `bench` with a trace, and `shot` with a held hour, ran end to end.

Not proved: Windows, macOS, phones, headsets, real graphics cards, the editor tools of any add-on, and C# games.

## Work plan

Each step leaves the kit's checks green.

1. **S** The `validate` line and its test. It stands alone and helps every game with the water template.
2. **S** `asset_placer` in the two lists, with its test and the sentence in `godot-addons`.
3. **S** The rows and skill lines: step 2 of design 09.
4. **M** `templates/joins/` with `sfx.gd`, `registry_loader.gd`, `bag_save.gd` and `sky_clock.gd`, and their smoke tests.
   Needs design 09's tool. `bag_save.gd` comes first: it is the one that keeps a player safe.
5. **S** `road_builder.gd` and `fence_bake.gd`, the same way.
6. **S** `Read-BenchTrace.ps1`.
7. **L** A flow template from Rillwake. A separate issue.

Stop after step 3 if design 09's smoke tool is not wanted: a template that nothing tests should not ship. Stop step 7 if
the copy from the graphics card takes more than about 1 ms at 128 by 64 cells.

## Open questions for the owner

1. **May the kit ship templates that need someone else's add-on?** None does today. Recommended: yes, for these, because
   each avoids a fault that loses sounds, items or loading screens. The other way is to keep the code in `docs/addons.md`.
2. **Report the faults upstream?** Beside those in design 09: Road Generator's leak. Recommended: yes, with your go-ahead.
   GLoot is not contacted; that is decided.
3. **Who can look at Rillwake and Sky3D on a real graphics card?** Ten minutes each would settle what could not be tested here.
