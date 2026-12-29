---
name: world
description: Use when a Godot 3D game has a world bigger than one scene, streams parts of it in and out, reuses level pieces, lays roads, rails or rivers along curves, or needs a floating origin for large distances.
---

# Building a big world in Godot 4.8

Godot 4.8 has no World Partition and no data layers. The patterns here stand in for them, each measured by
`tests/Test-World.ps1` (GDScript) and `tests/Test-WorldCs.ps1` (C#). Templates:
`${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/world/`: `chunk_streamer.gd` (`ChunkStreamer.cs`) and `road_ribbon.gd`
(`RoadRibbon.cs`). How the levels look (composition, value, silhouettes, a palette per area) is `look` §6.

## 1. Level pieces

- **A chunk is a scene.** Build each part of the world as its own scene (`world/chunks/chunk_<x>_<z>.tscn`), its origin at
  the corner with the lowest x and z, with what belongs there and nothing else. A missing file is an empty chunk. A piece
  used in many places (a house, a bridge) is a scene instanced into the chunks, never copied.
- **`GridMap` for modular building**: a `MeshLibrary` of pieces snapped to `cell_size` (2 m on each axis by default; set
  it to the kit's module, e.g. 4 x 3 x 4 m for rooms). Each item's name is its surface for footsteps
  (`game-audio/space.md` §5). Keep the pieces' pivots on the grid's corners, or every piece is off by half a cell.
- **Scale references in every level**: a door, a stair and the player capsule, which the `art` runner's scale rule and the
  lineup (`look` §2) check against.

## 2. Streaming chunks

`chunk_streamer.gd` (`ChunkStreamer.cs`) keeps a square of chunks around a target (the player or its camera). Defaults:
64 m chunks, `load_radius` 2 (5 x 5 loaded), `unload_radius` 3, `max_adds_per_frame` 1.

- **Loads run on a thread**: `ResourceLoader.load_threaded_request`, polled with `load_threaded_get_status`, taken with
  `load_threaded_get`. Only instancing and adding the scene stay on the main thread, `max_adds_per_frame` at a time.
  Measured (32 m chunks of about 1 MB of text scene, flown over at 40 m/s): loading on the main thread made the border
  crossings hitches, the worst over 100 ms, every one within 1.5 m past a border; loading on a thread left the worst
  frame under a quarter of that, with at most two hitches.
- **Unload with hysteresis**: a chunk is freed only past `unload_radius`, above `load_radius`. Measured: crossing one
  border back and forth 40 times loaded and freed nothing; a flight never held more than (2 x `unload_radius` + 1)^2.
- **Checks wait for `setup_done()`** (`SetupDone()`): true once every chunk around the target is in the tree. The
  `placement` runner uses it (`game-data` section 6); without a target it stays false, and the check says so.
- **Chunks arrive one by one**: requested and added nearest first, but a load finishes when the thread is done with it,
  so the player's own chunk can arrive after a neighbour's. Keep the player's own floor out of the streamed chunks (a low-detail ground for the whole world, or a loading pause until `chunk_loaded` fires for
  the player's chunk) at spawn and after a teleport.
- `threaded` off loads each chunk on the main thread when needed (all 9 of a 3 x 3 square in one frame): only for tests
  or a world small enough that it never hitches. A chunk loaded with plain `load()` in `_process` is the same hitch.
- A chunk freed by other code (destroyed, replaced by a level script) loads again while in range; a freed target stops
  the streamer where it is (both measured).

### The bench recipe

Measure the streaming before the art budget grows. A scene that flies a camera across chunk borders at the game's top
speed (`tests/world/flight.gd` is one: a camera and a streamer, reading `--streaming=sync` from
`OS.get_cmdline_user_args()`, whose monitor `world/streaming` reads 0 while the streamer is threaded and 1 while it is
not, so a run that ignored the flag fails), run as

```powershell
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 bench -Json -Quiet -Scene res://bench/flight.tscn -Warmup 1 -Seconds 20 -Sweep streaming=threaded,sync -Expect monitor:world/streaming=sweep
```

gives each mode's `maxMs` in `sweep.rows[]`, and in each run's `bench.<name>-<value>.json` the `hitches[]` with the
camera's `pos`: hitches that line up with chunk borders are the streaming's. `hotspots[]` names the worst cells. Run it
with the real chunks and with `-Headless` (CPU time only) as well as with a display.

## 3. A floating origin

A `Vector3` holds 32-bit floats: measured, 1 mm added to a position is 0.977 mm at 1 and 10 km out, and lost at 100 km,
where a position moves in steps of 7.8 mm (physics jitters and meshes shake long before that). With
`origin_shift_distance` above 0 (e.g. 2000 m) the streamer moves the world back to the origin when the target strays
that far: itself (and so its chunks), the target, and every node in the `floating_origin` group shift by whole chunks,
and `origin_shifted(shift)` tells the rest (particles, trails, a minimap). Measured: at x 150 with 100 m, the shift is
160 m (5 chunks of 32); the target lands at -10, still 150 in the world (`target_world_position()`). Each node moves
once: a camera (the target) under a player in the group moves with the player, not twice. Save positions
in world coordinates (`origin_offset` added back). An engine built with `precision=double` (a custom build of Godot and
its export templates) is the other route; not measured here.

## 4. Data layers

A layer (the quest's barricades, the festival dressing, the burnt version of the village) is a `Node3D` holding its
nodes, toggled per game state. Two traps, measured:

- **A hidden layer still collides**: `visible = false` stops drawing only. Set `process_mode` to
  `PROCESS_MODE_DISABLED` as well: its bodies leave the physics world (`CollisionObject3D.disable_mode` is remove by
  default) and come back when it is enabled again.
- A layer that is big or seldom on is a scene of its own, instanced when its state begins and freed after, not a hidden
  subtree costing memory.

## 5. Curves: paths, roads, rails, rivers

- `Path3D` holds a `Curve3D`; `PathFollow3D` (`progress`, `rotation_mode`, `loop`) moves a child along it (a cart, a
  patrol, a camera rail). The curve is baked into points every `bake_interval` (0.2 m by default): sample with
  `sample_baked` / `sample_baked_with_rotation` (and `up_vector_enabled` for banking), never by walking the control points.
- `CSGPolygon3D` with `mode` `MODE_PATH` and `path_node` sweeps a cross-section along a `Path3D` (a kerb, a pipe, a fence
  rail), one section every `path_interval` (1 m by default), `path_joined` for a loop. CSG is for blocking out (Godot's
  documentation calls it a prototyping tool and it costs more than a mesh): for the shipped level, bake it with
  `bake_static_mesh()` and `bake_collision_shape()` (or the editor's CSG menu) and save the result.
- `road_ribbon.gd` (`RoadRibbon.cs`, static `build(curve, width, step, uv_metres, start_trim, end_trim)`) makes a road,
  rail bed or river surface as a mesh: two edges `width` apart along the curve's turns and tilt, UV v in metres
  (`uv_metres` a repeat) and u across. Measured: a straight 100 m road 6 m wide has 101 sections and v 25 at the end, every
  face up by Godot's winding; on a bend it stays 6 m wide and centred on the curve. Build it at load or in a tool script,
  and give it a collider with `create_trimesh_shape()`.
- **Junctions**: end each road short of the junction (`start_trim`, `end_trim`, the junction's radius; measured, 5 m each
  end of 100 m runs from 5 to 95 m) and place a junction piece, modelled once, where the curves meet. Roads that run
  into each other z-fight and cross over.

When `road_ribbon.gd` and `CSGPolygon3D` are not enough (`godot-addons`): Road Generator for lanes and traffic (link the points
before the road enters the tree; do not commit its plugin as enabled), PathMesh3D for a modelled piece repeated along a path
(desktop only: bake it for phones and the web), Asset Placer to paint props by hand (keep it out of exports).

## 6. Set dressing

Scatter props, rocks and plants with a seeded generator (`procgen`): same seed, same dressing, so a bug report names
the seed. Keep scatter out of the walking path (a mask from the navigation mesh or the roads' curves) and in density
bands (dense at the edges, sparse in the play space). Vegetation, wind and terrain blending are #413's; HLOD and
visibility ranges (`GeometryInstance3D.visibility_range_end`) are #410's. A `VisibleOnScreenNotifier3D` lets a chunk's
heavy script sleep while it is off screen.

## 7. Not in Godot 4.8

| Asked for | In Godot 4.8 | Instead |
|---|---|---|
| World Partition | No | §2's chunk streamer |
| Data layers | No | §4: a `Node3D` per layer, hidden and disabled together |
| Landscape sculpting | No (no terrain node) | A terrain add-on; check `addons-status.json` and `doctor` before adopting one (#413) |
| HLOD | No HLOD builder | Visibility ranges (#410) |
| One-file-per-actor | No | A scene per chunk, pieces instanced into it |
