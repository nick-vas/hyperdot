# Rendering cost: budget by system, GPU passes, draw calls, shader compiles (Godot 4.8)

Measured on Godot 4.8 with Mesa's software Vulkan (lavapipe) and OpenGL (llvmpipe), so the counts hold on any GPU and the
milliseconds do not: measure those on the target hardware. `tests/Test-BenchRendering.ps1`, `tests/Test-ShaderBaker.ps1`
and `tests/Test-PerformanceSkill.ps1` hold the counts and names here; the milliseconds are from runs on this software
renderer, not held by a test.

## 1. A frame budget by system

`bench` splits the frame where Godot can measure it (`systemsMs`, JSON in `docs/json.md`):

| System | Field | What it is |
|---|---|---|
| Drawing, CPU side | `renderCpu` | the root viewport's render time on the CPU each frame: culling, sorting, submitting draw calls |
| Drawing, GPU side | `renderGpu` (and `gpuMs`) | the GPU time of the root viewport each frame: every pass, post-processing and the UI included |
| Physics | `physicsTick` | Godot's physics monitor, refreshed once a second with the slowest tick of that second; 60 ticks a second by default |
| Navigation | `navigationTick` | the same for navigation |
| Load | `loadMs`, `loadBreakdownMs` | one scene from `load()` to its first frame |
| First use | `pipelines`, `hitches[].pipelines` | shader pipelines compiled while measuring (§4) |

Scripts, animation and audio have no monitor of their own: Godot's `TIME_PROCESS` includes drawing and is refreshed once
a second, so `bench` leaves it out. When `renderGpu` is well under the frame time and `renderCpu` is small, the rest is
the game's own CPU work; profile it (`SKILL.md`, "Find the cause").

Write the budget as a table in `docs/STYLE.md` (or the plan's beta gate), one row per system with its milliseconds, and
hold each with a `bench` run: `-BudgetMs` for the frame, `-MaxDrawCalls` for submissions, `-MaxLoadMs` for loading.

## 2. GPU passes

`bench -GpuProfile` (with a display) runs Godot with `--gpu-profile` and returns `gpuPasses[]`: each render pass Godot
timed over the measured run, slowest first, with `avgMs`, `maxMs` and `percent`. Godot prints a profile about once a
second and leaves out passes near zero, so a light scene lists few. The passes differ by renderer (names from Godot's
source; the test holds that a lit scene's four slowest are among them):

| Renderer | Passes it reports |
|---|---|
| Forward+ | `Setup 3D Scene`, `Render Depth Pre-Pass`, `Pre Opaque Render`, `Render Opaque Pass`, `Render 3D Transparent Pass`, `Tonemap`, a `Process ... Compositor Effects` pass at each callback point, `Update Volumetric Fog`, `Setup Shadows`, `Render Directional/SpotLight Shadows` |
| Mobile | `Setup 3D Scene`, one `Render Opaque + Transparent + Tonemap` pass (subpasses), `Setup Shadows`, `Render Shadows` |
| Compatibility | `Setup 3D Scene`, `Render Shadows`, `Depth Prepass`, `Render Opaque Pass` |
| All three | `Frame Begin`, `Prepare Render Frame`, `Cull 2D Lights`, `Cull CanvasItem Tree`, `Render CanvasItems` (the UI and 2D) |

The end of each viewport is `vp_end` (Godot adds an id). In the editor, Debugger > Visual Profiler draws the same
passes per frame. `RenderingServer.viewport_get_render_info` and `Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME` give the
counts behind them.

## 3. Draw calls: what Godot batches

24 boxes, and 100 sprites of 8 by 8 pixels, counted with `Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME`:

| 3D | Forward+ | Mobile | Compatibility |
|---|---|---|---|
| 24 boxes, each its own mesh and material | 24 | 24 | 24 |
| 24 boxes sharing one mesh and one material | 1 | 24 | 24 |
| One `MultiMeshInstance3D` of 24 | 1 | 1 | 1 |

| 2D | Forward+ | Mobile | Compatibility |
|---|---|---|---|
| 100 sprites, one texture | 1 | 1 | 1 |
| 100 sprites, ten textures taking turns in drawing order | 100 | 100 | 100 |
| 100 sprites, ten textures, each texture's sprites drawn together | 10 | 10 | 10 |
| 100 sprites, one texture, each with its own `CanvasItemMaterial` | 100 | 100 | 100 |

So: Forward+ merges instances of one mesh with one material by itself; Mobile and Compatibility need a `MultiMesh`. In 2D,
consecutive items with the same texture and material share a draw call, on every renderer: pack textures into an atlas,
draw by texture (a parent per kind, or `z_index`), and share one material resource instead of one per node.
`rendering/2d/batching/item_buffer_size` (16384) is the most canvas item commands one draw call batches (Godot's documentation).

## 4. First use: shader pipelines and the baker

The first frame that draws a new material compiles its pipelines. A `ShaderMaterial` drawn for the first time 2 seconds
into a scene compiled pipelines in one frame (5 under Forward+ and 3 under Mobile here; the test holds at least 2), a
hitch of 0.3 to 3 seconds on lavapipe;
Compatibility compiled its GLSL in a hitch of 36 to 500 ms and counts no pipelines (its monitors stay 0). `bench` reports
`pipelines.load`, `.warmup` and `.measured` (each split as Godot's `PIPELINE_COMPILATIONS_*` monitors: canvas, mesh,
surface, draw, specialization) and on each hitch the pipelines compiled in its frame. `pipelines.measuredHitches` counts
the frames that compiled pipelines and were hitches: those a player sees the first time. Pipelines compiled in a frame
that stayed fast were hidden by the ubershader (below).

Two cures, both: show each visual once behind a loading screen (`SKILL.md`, "First-use hitches"), and bake.

**The shader baker** (Godot 4.5 and later): the export preset's Shader Baker > Enabled (`shader_baker/enabled=true` under
`[preset.N.options]` in `export_presets.cfg`, off by default) compiles the game's shaders into the export. Godot 4.8's source
offers it for Windows, Linux, macOS, Android, iOS and visionOS, not for Web or a dedicated server, and bakes for Forward+
and Mobile only. It bakes only in a Godot that draws with Vulkan, Metal or D3D12: a headless export skips it without a word.
Measured: a one-box Forward+ project's pack was 4 KB exported headless and 2.9 MB exported with a display. `export` therefore runs Godot with a display and the game's renderer for a preset that turns the baker on, and
says in `exports[].shaderBaker` whether it baked; on Linux CI start Xvfb and install Mesa's Vulkan driver
(`mesa-vulkan-drivers`) first (the kit's GitHub action does both when an exported preset bakes). `doctor` notes a Forward+ or Mobile preset that leaves it off (INFO).

Godot's documentation adds (not measured here): since 4.4 Godot draws with a general "ubershader" while a specialised
pipeline compiles in the background, which softens but does not remove these hitches.

## 5. Variable rate shading

`Viewport.vrs_mode` (`rendering/vrs/mode`): Disabled, Texture (a `vrs_texture` image says where to shade at a lower rate:
the edges of the screen, under the HUD) or XR (lower at the edge of each eye). Godot's documentation: Forward+ and Mobile,
on a GPU that supports it. Not measured here: measure the saving with `bench` on the target GPU before keeping it.

## 6. Not in Godot 4.8

| Asked for | Not in Godot 4.8 | Instead |
|---|---|---|
| Async compute | Not exposed to games | Compute shaders run on the render queue (`RenderingDevice`, `Compositor` effects); keep them small |
| Bindless rendering | Not exposed | Fewer materials, texture atlases and arrays (`Texture2DArray`) |
| A render graph | No user-facing graph | `Compositor` effects at Godot's callback points, `RenderingDevice` for passes of your own |
| Unreal-style PSO precaching | No separate precache step | The shader baker (§4) and showing each visual once while loading |
| Per-system CPU timing for scripts | No monitor | `dotnet-trace` (C#), the editor's Profiler (GDScript), or timing your own code with `Time.get_ticks_usec()` into a custom monitor |

Named blocks of the game's own code on a timeline, beside the hitches `bench` found: the godot-perfetto add-on
(`godot-addons`). Mark systems, not single enemies; it has no Web or iOS library.
