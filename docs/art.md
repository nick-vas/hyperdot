# Art and technical art: sources and tested facts

The research behind `asset-pipeline`, `godot-shaders-vfx` and `animation`, gathered on 2026-10-21 from Godot's
documentation and its 4.7.2 source, Blender's and Khronos's glTF documentation, Unity's and Unreal's root motion pages, and the
free libraries' own licence pages. The planned checks that keep a game's look consistent are designed in
[art-checks.md](art-checks.md).

Facts marked *tested* were run in Godot 4.7.2 on Linux. Rendering tests used the Compatibility renderer (OpenGL) under a virtual
display, because this machine has no Vulkan. The Forward+ and Mobile notes come from the documentation and the source.

## Sources

| Source | Used for |
|---|---|
| [Importing images](https://docs.godotengine.org/en/stable/tutorials/assets_pipeline/importing_images.html), [Import process](https://docs.godotengine.org/en/stable/tutorials/assets_pipeline/import_process.html), `ResourceImporterTexture` | Compression modes, mipmaps, Detect 3D, import defaults |
| [Multiple resolutions](https://docs.godotengine.org/en/stable/tutorials/rendering/multiple_resolutions.html) | Pixel art stretch settings: `viewport`, `integer` |
| [Importing 3D scenes](https://docs.godotengine.org/en/stable/tutorials/assets_pipeline/importing_3d_scenes/index.html) (formats, node type suffixes, import configuration) | glTF and `.blend` import, name suffixes, material extraction, LODs |
| [Blender `export_scene.gltf`](https://docs.blender.org/api/current/bpy.ops.export_scene.html), [glTF 2.0 specification](https://github.com/KhronosGroup/glTF/blob/main/specification/2.0/Specification.adoc) | Headless export, GLB versus glTF |
| [Shading language](https://docs.godotengine.org/en/stable/tutorials/shaders/shader_reference/shading_language.html), [GPU optimization](https://docs.godotengine.org/en/stable/tutorials/performance/gpu_optimization.html) | Shader stages, instance uniforms, fill rate, texture reads and branches |
| [Particle systems](https://docs.godotengine.org/en/stable/tutorials/2d/particle_systems_2d.html), `GPUParticles2D`/`3D`, `ParticleProcessMaterial` | Bursts, sub-emitters, trails, culling, what Compatibility lacks |
| [Renderers](https://docs.godotengine.org/en/stable/tutorials/rendering/renderers.html), `Environment`, `Viewport` | Post-processing per renderer, quality settings |
| [Using AnimationTree](https://docs.godotengine.org/en/stable/tutorials/animation/animation_tree.html), `AnimationNodeStateMachine*`, `AnimationMixer` | State machines, blend spaces, root motion |
| [Unity: Root Motion](https://docs.unity3d.com/Manual/RootMotion.html), [Unreal: Root Motion](https://dev.epicgames.com/documentation/en-us/unreal-engine/root-motion-in-unreal-engine) | Root motion versus in place; networking ("Root Motion from Montages Only ... suitable for network multiplayer") |
| [Mission Pinball Framework: `slides:`](https://github.com/missionpinball/mpf-docs/blob/main/docs/config/slides.md), [`slide_player:`](https://github.com/missionpinball/mpf-docs/blob/main/docs/config/slide_player.md) | The callout stack: one slide shown, the highest priority; mode priority plus a per-event adjustment; `expire` runs even while a slide is covered |
| Austin Shaw, *Design for Motion* (Focal Press 2015, 2nd edition Routledge 2019); [Motion Design School](https://motiondesign.school/) | Motion-graphics hierarchy, eye direction and energy curves for reward screens |
| Michael Azzi, [*Pixel Logic*](https://pixellogicbook.com/) (PDF, 2022 revision) | Pixel readability for low-resolution and dot-matrix displays |
| Jan Willem Nijman, *The Art of Screenshake* (INDIGO Classes, Control Conference, Amsterdam, 2013; [Game Developer's report](https://www.gamedeveloper.com/design/vlambeer-co-founder-shares-advice-on-building-better-action-games)) | `game-juice`: feedback built up from small tweaks |
| [Twelve basic principles of animation](https://en.wikipedia.org/wiki/Twelve_basic_principles_of_animation) (Wikipedia, CC BY-SA 4.0) | The principles; the skill paraphrases them |
| [Lospec](https://lospec.com), [GodotShaders licence](https://godotshaders.com/license/), [Kenney](https://kenney.nl/support), [OpenGameArt FAQ](https://opengameart.org/content/faq), Freesound's source code, [jsfxr](https://github.com/chr15m/jsfxr) | Licences of the free libraries |

## Tested in 4.7.2

- **Texture memory** of one 1024² image, by `compress/mode`:
  - Lossless: 4.19 MB.
  - Lossy: 4.19 MB, the same; it only saves disk.
  - VRAM Compressed (DXT1): 0.70 MB.
  - Basis Universal: 1.40 MB.
- **2D draw calls** for 100 `Sprite2D`:
  - One shared texture or one atlas: 1 call.
  - Ten textures in draw order: 10 calls.
  - The same ten textures interleaved: 100 calls.
- **The Texture Atlas import type**, run headless: it wrote no atlas and logged an error, and one run hung. Make the sheet
  another way.
- **Import defaults** are written to `project.godot` as `[importer_defaults]` `texture={...}`. They apply to files imported
  after that.
- **Move a source file together with its `.import` file.** The UID in the `.import` file keeps references valid after the
  move.
  - A scene saved by `ResourceSaver` from a script has no `uid=`, so moving the model breaks it.
  - A scene saved by the editor has the UID.
- **Name suffixes:** `-colonly` turned a mesh into a `StaticBody3D` with a `ConcavePolygonShape3D`.
- **Material extraction:** `materials/extract` and `_subresources` in a `.glb.import` file work headless.
- **LODs:**
  - A 66,048-triangle sphere imported with 9 LOD levels, the smallest 128 triangles.
  - It drew 2,064 triangles near and 258 far.
  - With `mesh_lod_threshold = 0` it drew 66,048 at every distance.
  - `ArrayMesh` has no LOD getter; `RenderingServer.MeshGetSurface(rid, 0)["lods"]` lists the levels.
- **Shaders:**
  - The four shaders in `godot-shaders-vfx` render with no errors.
  - A broken shader prints `SHADER ERROR` and the process still exits 0.
  - Headless, loading a shader does not compile it; `get_shader_uniform_list()` does. The `validate` runner relies on this to
    compile every `.gdshader`.
  - `instance uniform` works in `canvas_item` shaders under Compatibility.
- **Particles under Compatibility:**
  - GPU particles run.
  - Trails, sub-emitters, `EmitParticle` and SDF colliders are unsupported, and each prints a warning.
  - GPU and CPU particles cost about the same up to 1,000. At 10,000, CPU particles took about 10% more frame time. This was
    on a software rasteriser, so only the comparison means anything.
- **Effects a renderer does not support** only print a warning, so tier code has to check
  `RenderingServer.GetCurrentRenderingMethod()`.
- **C# class names:**
  - The particle classes are `GpuParticles2D`, `GpuParticles3D`, `CpuParticles2D` and `GpuParticlesCollisionBox3D`;
    `GPUParticles2D` does not compile.
  - `AnimationNodeBlendSpace*.Sync` is deprecated in 4.7 in favour of `SyncMode`.
  - Adding a blend point without a name warns.
- **State machine:**
  - `Travel` follows the transitions that are not `Disabled`, ignoring their conditions.
  - An `AtEnd` step queues a travel behind an attack.
  - With no path, `Travel` jumps straight there.
  - `Start` always cuts in.
- **Root motion:**
  - A clip moving the root bone 2 m in 1 s gave about 0.033 m per frame at 60 fps.
  - The bone stayed in place visually.
- **`bench`** now reports GPU time per frame (`gpuMs`), `primitives`, `textureMemoryMB` and `videoMemoryMB`. All four are 0
  under `-Headless`.
- **The callout stack** in `animation` (*tested*, plain C# on .NET 8, no Godot): a callout shows at once; a higher priority
  covers it; an equal priority waits until the one on screen ends; the covered callout then finishes the time it had left
  (0.5 s of 1 s); then the display is clear.

## Rigging, tested in 4.8 (#415)

`animation`'s [rigging.md](../.agents/skills/animation/rigging.md) and `game-juice`'s cancel windows and easing table,
measured headless by `tests/Test-Rigging.ps1`, `tests/Test-FootIKCs.ps1` and `examples/csharp`'s `CancelWindowsTests`.
The class names, the version each arrived in and the deprecations were read from the `doc/classes` XML at each
`4.x-stable` tag (2026-12-17); every engine class rigging.md names is checked to exist in 4.8.

- **Modifiers:** a `SkeletonModifier3D`'s result is gone after the frame. `get_bone_global_pose` between frames returns
  the pose without it; inside `Skeleton3D.skeleton_updated` it returns the modified pose.
- **Foot placement** (the kit's `templates/animation`, both languages): ankles within 0.1 mm of their place and soles
  within 0.1 degrees of the slope on flat ground, slopes of 20 degrees across (feet turned out 15 degrees, which they
  keep) and 25 along (with a 25 degree stride), a 0.2 m step, and the step again on a rig scaled 0.01 (an imported
  armature's scale); 20 to 248 mm off with the modifiers off. Measuring the leg in the skeleton's units instead of the
  world's left the scaled rig's hips up and a foot in the air. Lowering the hips by each foot's vertical drop alone left the
  forward foot on the 25 degree slope 9.1 mm short (its target moves along the slope's normal too); the template solves
  for the hip-to-target distance instead.
- **Spring bones** (defaults: stiffness 1, drag 0.4, no gravity; a 0.6 m tail): a 1 m teleport left the tip 0.96 m
  behind and settled within 5 mm after 40 frames; `reset()` after the move: 0.0 mm.
- **`LookAtModifier3D`:** `primary_limit_angle` 120 degrees stops the head at 60 either side.
- **Ragdoll:** `PhysicalBoneSimulator3D.influence` 0 gives back the animated pose to under 1 mm; 0.5 blends rotations,
  so a pole's top was at about 0.9 m between 1.1 m standing and about 0.4 m fallen (0.91 and 0.41 here; the test
  checks the order and bounds, since a ragdoll settles a little differently with the solver).
- **Blend-shape tracks:** keyed 0 to 1 over 1 s, 0.25 at 0.25 s.
- **Easing:** `game-juice`'s table is checked against `Tween.InterpolateValue` to 0.01.
- **Deprecated:** `SkeletonIK3D` since 4.0, the `Skeleton3D` pose override and physical-bone calls since 4.3,
  `_process_modification` since 4.5. `doctor` warns on `SkeletonIK3D`, the pose override and `_process_modification`;
  the physical-bone calls share their names with `PhysicalBoneSimulator3D`'s, so text cannot tell them apart.
- **Not run here:** retargeting (`BoneMap`, `RetargetModifier3D`), `SoftBody3D` cloth, motion warping, pose search and
  procedural stepping; rigging.md says so beside each.

## Water, tested in 4.8 (#412)

`godot-shaders-vfx`'s [water.md](../.agents/skills/godot-shaders-vfx/water.md) and the templates in `templates/water`,
drawn under Forward+, Mobile and Compatibility by `tests/Test-Water.ps1`, with the C# twin of the CPU waves in
`tests/Test-WaterCs.ps1`.

- **CPU and GPU agree:** curtains along x and along z moved by `water_waves.gdshaderinc` and read back from the picture
  are within a pixel (8 mm) of `WaterWaves`' displacement on every renderer. The height over a point needs the point that rested elsewhere:
  taking the displacement of the point itself is off by up to 19 cm with the default waves.
- **The shader:** colour by linearised depth (unchanged by the camera's near and far planes), refraction that does not
  smear an object over the water onto it (a copy without the depth test does, which the test catches), shore and crest
  foam, and a box under the water showing through.
- **Buoyancy** (`buoyancy.gd` and `Buoyancy.cs`): a 1 m box rides 0.25 m over the waves when its centre of mass is
  lowered, and rolls over without that at any of three drags; in calm water the stability rule in the skill holds.
- **Not run:** FFT oceans, reflections on the water, shore-breaking waves, flow maps, ripples and caustics are recipes
  in the skill, not tested.

## Post-processing, tested in 4.8 (#414)

`godot-shaders-vfx`'s [post-processing.md](../.agents/skills/godot-shaders-vfx/post-processing.md), drawn under
Forward+, Mobile (Mesa's lavapipe) and Compatibility (llvmpipe) by `tests/Test-PostProcessing.ps1`, with the dynamic
resolution template's C# twin in `tests/Test-PostProcessingCs.ps1`. Every `Class.property` and project setting the
section names is checked to exist in 4.8, and its tonemapping and glow tables are read from the skill and compared.

- **Tonemapping:** grey at seven scene values under each tonemapper, the same within 3 of 255 on Forward+ and
  Compatibility. Godot's default `tonemap_white` of 1 makes Reinhard linear and filmic and ACES clip at 1; AgX keeps an
  18% card at 118 as linear does. Mobile keeps scene values only up to 2.
- **Exposure:** `tonemap_exposure` and `exposure_multiplier` 2 take the grey card from 118 to 162 on every renderer;
  ISO and the physical camera do nothing with physical light units off. With them on, the card at f/16 1/100 ISO 100
  reads about 120, 37 and 6 in suns of 100,000, 10,000 and 1,000 lux (Mobile 0 in the last), and each of f/8, 1/25 s and ISO 400 gives four times
  the light. The physical camera's focal length implies a 24 mm tall sensor.
- **Glow:** Compatibility glows from emission and an unshaded shader's `ALBEDO` well above 2, and from lit surfaces
  only when very bright: a card lit to 4 does not glow there, one lit to 8 does. Godot does not warn.
- **Grading:** brightness, saturation, a 1D LUT, a 3D LUT built in code, and the kit's neutral LUT
  (`templates/post/neutral_lut_32.png`) imported as a Texture3D, which moves each channel by (v - 0.5) / 31: Godot
  samples a LUT without a half-texel offset.
- **Anti-aliasing:** MSAA on all three; FXAA, SMAA and depth of field on Forward+ and Mobile; TAA and FSR 1.0 and 2.2 on
  Forward+ only (bilinear elsewhere), each missing one with one Godot warning. A Compositor effect's callback runs on
  Forward+ and Mobile and silently never on Compatibility. A custom unshaded shader's `ALBEDO` 0.5 shows 188 on Forward+
  and Mobile and 128 on Compatibility.
- **Templates** (`templates/post`): the vignette, film grain, chromatic aberration and sharpening screen shaders match
  their parameters to within a pixel value or a fraction of a pixel; dynamic resolution against a model GPU settles
  without swinging, and live drops to its floor over budget and climbs back under it on every renderer. Removing its
  headroom makes it swing between 0.8 and 0.85, which the test catches.
- **Not run here:** costs on a GPU (Mesa gives CPU times, printed but not checked), auto exposure over time, and
  Compositor-built motion blur, lens flare and local exposure (`docs/roadmap.md`).

## Palette check (`shot`)

`shot` checks every screenshot against the palette table in `docs/STYLE.md` (every `#RRGGBB` in the table rows under
`## Palette`; several in one cell are a ramp). It reports and warns; `-MaxOffPalettePercent <n>` fails the run
(`shot-off-palette`) when more than n% of a picture is off the palette, and stops with `no-palette` before Godot starts when
there is no palette to check against. The pixels are read by `ci/godot/tools/Palette.cs`, compiled into PowerShell with
`Add-Type` like the `sfx` synth, so it needs no Godot, no display and no Python, and runs the same on Windows.

- **Distance: CIEDE2000** (Sharma, Wu and Dalal, "The CIEDE2000 color-difference formula: implementation notes,
  supplementary test data, and mathematical observations", 2005), from sRGB through linear light and CIELAB (D65). The
  self-test checks six of the paper's test pairs to four decimals. A plain RGB distance is useless as a stand-in: around
  `#00FFFC` a step of 155 sRGB units is one CIEDE2000 unit (measured over a 3-level grid of the whole cube).
- **Default tolerance 3** (`-PaletteTolerance`, 0.5 to 50). Measured over the same grid, one 8-bit level in each channel
  (rounding, dithering, an sRGB round trip) moves a colour by up to 2.40 (at `#1B1818`; dark near-greys are the most
  sensitive), two levels by up to 4.76. CIEDE2000 1 is about one just-noticeable difference, so 3 takes in rounding and
  dithering everywhere while a colour a viewer would call different is out. The C# example's coral, white, grey and gold come
  out of Godot exactly.
- **Blends are not bloat.** A colour within the tolerance of a mix of two palette colours that are both on screen is a
  blend: anti-aliased edges, filtered sprites, translucent panels. Mixes are tried in sRGB (Godot's 2D blending) and in
  linear light (3D, MSAA, HDR 2D). On a generated 1920x1080 picture of the template palette with an anti-aliased disc
  blended each way and thin white strokes, 0.39% of the pixels were blends and none were off; on `textsize-fixture`'s menu
  (white text and a button on grey, Godot's default theme) every anti-aliased text pixel was a blend.
- **Clusters, not pixels.** Off-palette colours are grouped, most common first, into clusters of colours within the
  tolerance of each other. A cluster covering at least 0.1% of the picture (a 45x45 patch at 1080p) counts in
  `offPalettePercent`; smaller ones are `scatteredPercent` (noise, grain, the corner where three colours meet), listed in
  `colours[]` with `counted: false` but never failing the run. On generated pictures: a green box over 5% gives 5.00% off
  and names `#2EC27E`; 0.5% of single pixels in random colours gives 0% off and 0.49% scattered; a vertical gradient over a
  third of the screen gives 33.33% off in five clusters. The C# example's gold ball (0.037%) is listed but not counted.
- **Time:** about 0.2 to 0.4 s for a 1920x1080 picture with tens to thousands of colours; 3 s for the worst case, every
  pixel a different random colour (1.95 million colours), on four cores.
- **Not handled:** lighting. A lit 3D scene shades every palette colour towards black and white, which is not a blend of
  two palette colours; check flat-shaded and 2D screens, or raise the tolerance knowingly. A colour that happens to lie on
  the line between two palette colours (an olive between red and green) passes as a blend; `blendPercent` shows how much.

## Not verified here

- The Blender export command, because Blender is not installed. It matches the current Python API documentation.
- Forward+ and Mobile rendering numbers, because this machine has no Vulkan.
- Sonniss's licence: its site returned 403. Read the License.pdf inside the bundle you use.
- Freesound's FAQ page also returned 403. Its licence list was read from the site's source code.
- The Game UI Database (gameuidatabase.com) returned 403; it is named from its public reputation, not read.
- The 0.25 to 2 s length of reward callouts and the study advice in `animation` come from a reading list the owner supplied,
  not from a measurement. *The Art of Screenshake* is cited from Game Developer's report of it; the video was not watched here.
