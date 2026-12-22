# Geometry at a distance: HLOD, impostors, scattering, modular kits, culling (Godot 4.8)

Measured by `tests/Test-Geometry.ps1` under a display, on Forward+ and Compatibility (they agree unless a line says
otherwise): objects, triangles and draw calls from `RenderingServer.get_rendering_info`, render CPU time from
`viewport_get_measured_render_time_cpu`, on a software renderer (Mesa's lavapipe and llvmpipe), so compare times with each
other, not with a player's machine. Templates: `${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/geometry/` (`impostor.gd`
and its C# twin `Impostor.cs`, held by `tests/Test-GeometryCs.ps1`). The HLOD example is
`${CLAUDE_PLUGIN_ROOT}/tests/geometry/hlod.tscn`.

## 1. HLOD: a group swapped for one proxy with visibility ranges

A building of four detail meshes (48 triangles) and one proxy block (20 triangles). The proxy has
`visibility_range_begin` 50 and `visibility_range_begin_margin` 5; walking the camera out to 56 m and back:

| Set-up | 10 to 53 m going out | 56 m | 53 to 47 m coming back | 44 m |
|---|---|---|---|---|
| Details with `visibility_parent` = the proxy, fade off (`hlod.tscn`) | details (48) | proxy (20) | proxy (20) | details (48) |
| The same, proxy `visibility_range_fade_mode` Dependencies | details, both from 47 m (68) | proxy (20) | both, cross-fading (68) | details (48) |
| Each detail with its own `visibility_range_end` 50, margin 5 | details (48) | proxy and 3 details (56) | proxy and 3 details (56) | details (48) |

- **Use `visibility_parent` for a group.** A node's range is measured from the camera to that node, so parts spread over
  a building switch one by one: with their own ranges the roof went at 56 m while the front wall, 4 m nearer, stayed and
  overlapped the proxy. With `visibility_parent` pointing at the proxy, the details draw exactly while the proxy is out of
  its own range: the whole group swaps at once, and the details need no range of their own.
- **The margin is hysteresis with the fade off**: going out, the swap happens at begin + margin (55 m); coming back, at
  begin - margin (45 m). Standing on the line does not flicker. **With the fade on, the margin is the cross-fade band**:
  both levels draw from 45 to 55 m, which costs both while it lasts. Dependencies on the proxy fades its
  `visibility_parent` children with it.
- Clearing `visibility_parent` at run time leaves the former parent drawn at every distance (measured): set ranges and
  parents in the scene, or rebuild the group, instead of switching them while it plays.
- An HLOD of HLODs works the same way: a district proxy is the `visibility_parent` of each building's proxy.
- The proxy is a mesh made from the group: merge and decimate it in Blender, or bake it at load with
  `ImporterMesh.generate_lods` (a 16,640-triangle sphere gets 11 levels).

## 2. Impostors: a far model as one quad

`impostor.gd` (`Impostor.cs`): `bake(model, host, pixels, light, environment)` renders a copy of the model once into a
texture with a transparent background (it awaits a drawn frame; headless it returns null), `sprite(texture, bounds)`
makes a `Sprite3D` that turns around Y (`BILLBOARD_FIXED_Y`), cuts its background with `ALPHA_CUT_DISCARD`, is unshaded
and casts no shadow, and `link(model, quad, distance, margin)` swaps them by distance: every part of the model follows the
quad (`visibility_parent`), so the model swaps as one, and a part's own ranges (hand-made LODs) still apply. `bounds`
counts meshes only: a lamp's 10 m range does not make the quad 20 m wide.

- A tree of 2 meshes 30 m away covered 2,860 pixels; its 256-pixel impostor covered 2,838 (under 1% apart).
- Linked at 40 m with margin 2: the model draws to 42 m going out, the quad from there; coming back, the model returns
  at 38 m. A model 30 m wide linked at 40 m drew both its parts at 39 m and only the quad at 41 m: with ranges of their
  own, both parts (41.8 m away) would have gone before the quad came.
- The quad shows one view, the model's front, from every side: right for round things (trees, rocks, a distant tower),
  wrong for a long building seen end on. For that, bake 8 views around Y and pick the frame by the camera's angle in a
  shader, or keep a low-poly proxy (section 1). The light is baked in: bake with the scene's sun and environment, and
  rebake when the time of day changes much.

## 3. Scattering: many copies as one MultiMesh

| 10,000 boxes, one mesh and material | Objects | Draw calls | Render CPU a frame |
|---|---|---|---|
| `MeshInstance3D` nodes, Forward+ | 10,000 | 1 | over 3 times the MultiMesh's |
| One `MultiMeshInstance3D` | 1 | 1 | the base |
| `MeshInstance3D` nodes, Compatibility | 10,000 | 10,000 | over 1.5 times the MultiMesh's |

- **Forward+ merges the draws of copies that share a mesh and material, but still culls each node**;
  Compatibility (web and older phones) draws each one. A `MultiMeshInstance3D` is one object either way.
- `doctor` notes (INFO) a scene file with 100 or more `MeshInstance3D` nodes of one mesh and material, or instances of one
  `.glb`, with no script of their own.
- Fill one in the editor (select the MultiMeshInstance3D, MultiMesh > Populate Surface) or in code
  (`multimesh.instance_count`, then `set_instance_transform` for each). Per-copy tint: `use_colors` and
  `set_instance_color`.
- A MultiMesh is culled as one box: split a forest into one MultiMesh per area (a chunk of the world skill's streamer) so
  the parts behind the camera are skipped.
- A MultiMesh has no collision: put the copies' shapes on one `StaticBody3D`. Copies that move, break or carry a script
  stay nodes.

## 4. Modular kits

- **One grid for every piece.** Pick the unit first (2 m, `GridMap`'s default `cell_size`, or 4 m) and model walls,
  floors and stairs to whole units, so pieces snap with no gap.
- **Pivot on a grid corner**, the same corner on every piece, with the piece's front facing +Z (`Vector3.MODEL_FRONT`, the side`n  `impostor.gd` bakes; a camera looks along -Z): rotating
  by 90 degrees keeps it on the grid.
- **Walls take their thickness inward from the grid line**, so two rooms back to back do not overlap and z-fight.
- **One texel density for the kit** (texture pixels per metre, the same on every piece), and trim sheets for edges, so
  neighbouring pieces match.
- Reuse the same few meshes: copies of one mesh are what MultiMesh, `GridMap` (a `MeshLibrary` of the kit) and Forward+'s
  merged draws need.
- Test the seams: a `shot` of a corner, a T-junction and a stair landing under the game's lighting.

## 5. LODs: what the threshold buys

`bench -Sweep lod=0,1,8 -Expect monitor:view/lod_threshold=sweep` on `tests/geometry/lod_field.tscn` (64 spheres of
16,640 triangles, 6 to 160 m away, the viewport's `mesh_lod_threshold` set from `--lod=` and read back by the monitor, so
a run that ignored the flag fails):

| `mesh_lod_threshold` | Triangles a frame |
|---|---|
| 0 (LOD off) | 998,400 |
| 1 (Godot's default) | 4,136 |
| 8 | 704 |

Run the same sweep on the game's busiest view before turning LOD off for a "crisper" look, and raise the threshold on
low-end presets only if a `shot` shows no popping.

## 6. Culling

- Frustum culling is automatic. Visibility ranges are distance culling: give small props a `visibility_range_end` (grass
  and pebbles at 30 to 60 m), fading them out with Self.
- `OccluderInstance3D` culls nothing until Project Settings > Rendering > Occlusion Culling > Use Occlusion Culling is
  on (off by default; `doctor` warns). Bake occluders for big walls and buildings, not for props.
- `VisibleOnScreenEnabler3D` stops a node's processing while it is off screen: drawing skips it already, its scripts do not.

## 7. Texture streaming (experimental)

Godot 4.8 adds texture streaming as an experimental feature: `StreamedTexture2D`, `TextureStreaming` and the importer
`ResourceImporterStreamedTexture` exist, and the settings `rendering/textures/streaming/enabled` (false),
`memory_budget_mb` (512) and `max_lod` (3). Leave it off for a shipped game until a test of the game's own textures shows
it loads in time; for now, cut texture memory with VRAM compression and smaller mipmapped textures (section 1 of the
skill).

## 8. Not in Godot, and what to do instead

| Elsewhere | In Godot 4.8 |
|---|---|
| Nanite (virtualized geometry, any triangle count) | Imported LODs (section 5), HLOD (section 1) and a triangle budget checked with `bench` |
| GPU-driven rendering (culling and draws on the GPU) | MultiMesh for copies (section 3); fewer, bigger objects |
| Hierarchical instanced static meshes (culled per cluster) | One MultiMesh per area of the world (section 3) |
| Hi-Z occlusion culling (from the depth buffer) | `OccluderInstance3D` with occlusion culling on (section 6) |
| Virtual texturing | Atlases and compression; texture streaming is experimental (section 7) |
