# Water: waves, depth colour, refraction, foam, buoyancy (Godot 4.8)

Godot has no water node: water is a shader on a subdivided plane, with the same waves on the CPU for anything that floats.
Templates: `${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/water/`. `tests/Test-Water.ps1` draws them under Forward+, Mobile and
Compatibility (on Mesa's software renderers) and holds the numbers here; `tests/Test-WaterCs.ps1` holds the C# twin.

| File | What it is |
|---|---|
| `water_waves.gdshaderinc` | Three Gerstner waves (`wave_a`, `wave_b`, `wave_c`: direction x, z, steepness, wavelength in m) and `wave_time` |
| `water.gdshader` | The water: includes the waves, colour by depth, refraction with the depth test, shore and crest foam |
| `water_waves.gd`, `WaterWaves.cs` | `WaterWaves`: sets `wave_time` each frame, reads the waves from the material, `height_at(x, z)`, `is_under(point)` |
| `buoyancy.gd`, `Buoyancy.cs` | A child of a `RigidBody3D` that floats it on a `WaterWaves` (each twin takes its own language's) |

## 1. Set it up

1. A `MeshInstance3D` with a `PlaneMesh` at the water's rest height, subdivided to about a tenth of the shortest
   wavelength (3 m by default: 0.3 m cells or finer), unrotated and unscaled. The shader uses world coordinates
   (`render_mode world_vertex_coords`), so tiles of water meet without seams.
2. A `ShaderMaterial` with `water.gdshader` and `water_waves.gdshaderinc` beside it (the include is found relative to the
   shader).
3. A `WaterWaves` node with that material and `level` set to the plane's y. Ask it, never the shader, where the water is.

## 2. CPU and GPU in step

- **Time from the CPU.** The waves move with `wave_time`, which `WaterWaves` sets every frame from its own clock. The
  shader's `TIME` counts from the engine's start, wraps at 3600 s (`rendering/limits/time/time_rollover_secs`) and cannot be
  read by a script, so a CPU copy of it drifts. `wave_time` reaches the GPU as a 32-bit float, whose steps grow with it
  (about a millisecond after 2 hours, 16 ms after 36): in a game left running for days, reset the clock (`time = 0.0`)
  at a level change or when the water is off screen.
- **The same formula in three places.** Changing a wave in the include means changing `water_waves.gd` and `WaterWaves.cs`
  too; their `default_wave` must equal the include's defaults (the tests compare them). Change waves at run time on the
  material and call `refresh()`.
- **The height over a point is not the displacement of that point.** Gerstner waves move points sideways as well as up, so
  the water over (x, z) is the point that rested somewhere else. `height_at` searches for it (eight steps; each multiplies
  the error by at most the waves' summed steepness, 0.6 by default) and is within 0.1 mm of a 60-step search. Taking `displacement(p).y`
  instead is off by up to 19 cm with the default waves (0.55 m of summed amplitude): boats sink into crests and the
  underwater fog flickers.
- **Measured:** curtains along x and along z, moved by the include and read back from the picture, agree with
  `WaterWaves.displacement` within a pixel (8 mm) on all three renderers, so the CPU has the shader's sideways movement
  as well as its height; reading each column as the point's own displacement is off by more than 4 cm (6 and 12 cm measured).
- Keep the steepnesses' sum under 1: at 1 the crests come to a point, above it they loop over themselves.

## 3. What the shader gets right

- **Depth colour from linear depth.** The depth texture holds non-linear values. `view_depth()` turns one into metres with
  `INV_PROJECTION_MATRIX`; under Compatibility the value is OpenGL's and needs `* 2.0 - 1.0` first
  (`#if CURRENT_RENDERER == RENDERER_COMPATIBILITY`). Measured: the colour is the same with near 0.05 and far 4000 as with
  0.5 and 60, and moves further from the floor's at each depth from 0.25 to 3.5 m. `depth_fade` sets the metres from
  shallow to deep colour, `clarity` the metres the floor shows through.
- **Refraction without smearing.** The ground behind is read from `hint_screen_texture` a little aside, along the waves'
  slope turned into the camera's frame (zero on flat water; the view-space normal would shift everything on calm water). Where that sample is in front of
  the water (`behind < surface`), it reads straight behind instead. Measured: a red box over the water smears no pixel
  onto it; without the test, dozens of pixels at 640x360 (the test requires at least 30).
- **Ground light is not lit twice.** What is seen through the water is already lit in the screen texture, so it goes to
  `EMISSION`; the water's own colour and the foam are `ALBEDO`. A box under the water shows through.
- **Foam by depth difference.** Shore foam where less than `shore_foam` metres of water are behind the pixel (read without
  the refraction offset, so the line holds still); crest foam above `crest_foam_height`. Both measured: with
  `shore_foam` 0 the shore's foam goes (the shader tests for 0: `smoothstep` with equal edges is undefined in GLSL), with
  a low crest height the crests foam.
- **What reading the screen costs.** A material that reads the screen or depth texture is drawn in the transparent pass,
  after a copy of the opaque picture: it casts no shadow and writes no depth for what comes after it. Measure the cost
  with `bench` on the target GPU (with and without the water); Mesa's software renderers give CPU times, not a GPU's.

## 4. Floating and going under

- `buoyancy.gd` (or `Buoyancy.cs`, which takes a `WaterWaves.cs`) as a child of the `RigidBody3D`: each point below the
  surface pushes up in proportion to its depth (capped at `max_depth`), so the points sit `float_depth` under calm water; Godot's own damping (`linear_damp`,
  `angular_damp`) is set from the share of points under.
- **Ballast.** Points at the bottom push from below the centre of mass, which tips the body. Lower the centre of mass
  (`center_of_mass_mode` Custom, about a third of the height below the middle). Measured on the default waves: a 1 m box
  ballasted 0.35 m down rides with its centre 0.25 m over the surface and never tips past 50 degrees; the same box
  without ballast is rolled over at drag 2, 4 and 10. In calm water it is upright while the points' mean squared distance
  across the tilt divided by `float_depth` exceeds their depth below the centre of mass (0.25 / 0.25 against 0.5 for the
  defaults): tilted 10 degrees without ballast it rights itself at `float_depth` 0.25 and rolls over at `float_depth` 1.0.
- **Underwater.** Switch on `WaterWaves.is_under(camera.global_position)`: an `Environment` with fog
  (`fog_enabled`, `fog_light_color` the deep colour, `fog_density` about 0.1) and a tint, and the caustics below. Use the
  near plane's corners, not only the camera's centre, if the camera can sit half in the water.

## 5. Not in the template

Each of these is a known recipe the kit has not run; build it on the template and test it as above.

| Want | How in Godot 4.8 |
|---|---|
| An ocean of many waves (FFT) | A compute shader through `RenderingDevice` writing a displacement texture the water samples; Forward+ and Mobile only (Compatibility has no compute). The CPU then reads the same texture back (`texture_get_data`), a frame late, or keeps a few Gerstner waves for buoyancy |
| Reflections | Forward+: `Environment.ssr_enabled` (only what is on screen). Any renderer: a `ReflectionProbe`, or the planar reflection template (`lighting`, `shadows.md`), a second render |
| Waves breaking at the shore | A signed-distance texture to the coast baked once; scale the steepness down and turn the direction towards the shore by it |
| Rivers | A flow map (RG = direction): two UV offsets half a cycle apart, blended, so the texture never stretches |
| Ripples from things entering | A small `SubViewport` running a wave equation in a `canvas_item` shader, fed points by script, sampled as a normal map |
| Caustics | A `Decal` on the ground under the water with a scrolling caustic texture, or a light's `light_projector` |
| Wet ground at the edge | `materials` (roughness down and albedo darker by height over the water) |
