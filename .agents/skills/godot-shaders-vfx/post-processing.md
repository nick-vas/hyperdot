# Post-processing: tonemapping, exposure, grading, anti-aliasing and screen effects

Measured in Godot 4.8 under Forward+, Mobile and Compatibility by `tests/Test-PostProcessing.ps1` (#414), on Mesa's
software renderers: what is drawn is checked, but costs are CPU times there, not a GPU's. Pixel values are what the screen
shows, 0 to 255 (sRGB). A scene value is light as the renderer adds it up: an 18% grey card in a sun of energy 1 is 0.18, a
white one in a sun of 4 is 4.0. Templates: `${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/post/`.

## 1. What each renderer draws

| Feature | Compatibility | Mobile | Forward+ |
|---|---|---|---|
| Tonemapping, exposure, adjustments, colour-correction LUT | yes | yes | yes |
| Scene values above 1 | yes | clipped at 2 | yes |
| Glow from lit surfaces | only when very bright (4 no, 8 yes) | yes | yes |
| Glow from emissive surfaces and unshaded `ALBEDO` | yes | yes | yes |
| MSAA (`msaa_3d`) | yes | yes | yes |
| FXAA, SMAA (`screen_space_aa`) | no | yes | yes |
| TAA (`use_taa`) | no | no | yes |
| 3D scale (`scaling_3d_scale`), bilinear | yes | yes | yes |
| FSR 1.0 and FSR 2.2 (`scaling_3d_mode`) | bilinear | bilinear | yes |
| Depth of field (CameraAttributes) | no | yes | yes |
| Compositor effects | no | yes | yes |
| Screen shaders on a `ColorRect` (§6) | yes | yes | yes |

Godot prints one warning for each missing effect except Compositor effects, which do nothing silently on Compatibility,
and glow, whose missing part gives no warning. `doctor` warns about TAA and FSR on a project, or an Android, iOS or Web
export preset, drawn by Mobile or Compatibility, and notes FXAA, SMAA, depth of field and glow under Compatibility, set in the project, a scene or a script.

Two traps measured here:
- Under Compatibility a custom `render_mode unshaded` shader's `ALBEDO` is taken as already displayed: `ALBEDO = vec3(0.5)`
  shows as 128 there and 188 under Forward+ and Mobile. Emission differs the same way, in a
  `StandardMaterial3D` too (energy 0.5: 128 and 188); lit albedo agrees on all three.
- Mobile keeps scene values only up to 2: a highlight at 4 or 16 looks the same as one at 2, so AgX and ACES reach their
  brightest sooner there, and glow is weaker.

## 2. Choosing a tonemapper

`Environment.tonemap_mode`, with `Environment.tonemap_white` for Reinhard, filmic and ACES (Godot's default is 1.0), and
`Environment.tonemap_agx_white` (16.29) and `Environment.tonemap_agx_contrast` (1.25) for AgX. Grey at each scene value,
as displayed (Forward+ and Compatibility; Mobile the same up to 0.18, then §1):

| Tonemapper | 0.05 | 0.18 | 0.5 | 1 | 2 | 4 | 16 |
|---|---|---|---|---|---|---|---|
| Linear | 63 | 118 | 188 | 255 | 255 | 255 | 255 |
| Reinhard, white 1 | 63 | 118 | 188 | 255 | 255 | 255 | 255 |
| Reinhard, white 6 | 62 | 109 | 157 | 190 | 218 | 242 | 255 |
| Filmic, white 1 | 79 | 150 | 217 | 255 | 255 | 255 | 255 |
| Filmic, white 6 | 64 | 124 | 181 | 213 | 235 | 250 | 255 |
| ACES, white 1 | 60 | 149 | 224 | 255 | 255 | 255 | 255 |
| ACES, white 6 | 54 | 134 | 203 | 231 | 246 | 253 | 255 |
| AgX | 58 | 118 | 172 | 203 | 225 | 239 | 255 |

- At Godot's default white of 1, Reinhard is linear and filmic and ACES clip everything from 1 up: a sky, a lamp and a lit
  wall all turn the same white. Raise `tonemap_white` (6 is a start: the scene value that reaches white).
- AgX keeps an 18% grey where linear does (118) and keeps highlights apart up to its white, 16.29: the default for a 3D
  game with bright skies, fire or magic. Switching from linear to AgX keeps the exposure; filmic and ACES brighten the
  mid-tones (150 and 149 at white 1).
- Bright colours: a red of (1, 0.05, 0.05) at 8 times shows as (255, 170, 170) linear, (255, 203, 203) filmic, (255, 208,
  196) AgX and (255, 252, 234) ACES: ACES turns a bright saturated light almost white, AgX keeps more of its hue.
- `tonemap_agx_contrast` turns around the mid grey: at 1.0, 1.25 and 1.5 the 18% card stays 118 while a scene value of 1
  shows 196, 203 and 208. `tonemap_agx_white` 4 makes 4 white.

## 3. Exposure

Every exposure control multiplies the scene value before the tonemapper. On an 18% grey card in a sun of energy 1 (118
displayed), each of these doubled it to 162 on all three renderers:
- `Environment.tonemap_exposure` 2.0, on the WorldEnvironment;
- `CameraAttributesPractical.exposure_multiplier` 2.0, on `WorldEnvironment.camera_attributes` or `Camera3D.attributes`.

With physical light units off (Godot's default) these change nothing (the card stays 118): `CameraAttributes.exposure_sensitivity`
(ISO), and the whole physical camera, `CameraAttributesPhysical.exposure_aperture` and `CameraAttributesPhysical.exposure_shutter_speed`.

Setting exposure from a grey card, with linear tonemapping first:
1. Put a matte 18% grey card (albedo `#767676`, the sRGB code of 0.18) where the key light falls, facing it, and take a
   `shot`.
2. Read the card's pixel. Exposure is right when it reads 118: multiply `tonemap_exposure` by 0.18 divided by the
   pixel's linear value (`Color.srgb_to_linear()` of it), and the card is 118.
3. Switch to the tonemapper you want: AgX keeps the card at 118; with filmic or ACES lower the exposure until the card is
   back at the 0.18 column of the table.
4. Record the exposure in the STYLE.md Grading table (`Environment.tonemap_exposure`), so `art` and `shot` hold every
   level to it.

### The physical camera (physical light units on)

`rendering/lights_and_shadows/use_physical_light_units` on: lights in lux (`DirectionalLight3D.light_intensity_lux`) and
the camera exposed by `CameraAttributesPhysical`. An 18% grey card facing the sun, at Godot's default camera (f/16, 1/100 s,
ISO 100, from `exposure_aperture`, `exposure_shutter_speed` and `CameraAttributes.exposure_sensitivity`):

| Sun | f/16 1/100 ISO 100 | two stops more light (f/8, 1/25 s or ISO 400) |
|---|---|---|
| 100,000 lux (a sunny day) | 120 | |
| 10,000 lux | 37 | |
| 1,000 lux | 6 | 21 |

- Each stop doubles the light: f/8, 1/25 s and ISO 400 are each two stops, four times. Mobile shows the darkest
  card, 1,000 lux at f/16, as 0, and 18 at two stops more.
- The photographer's sunny-16 rule holds: 100,000 lux at f/16, 1/100 s, ISO 100 shows the grey card at about 120 (118 is
  right). Indoors and at dusk open up from there by the camera manual's stops, then check with the grey card (above).
- With the units on and no CameraAttributes anywhere the picture is white (`doctor` warns). A `CameraAttributesPractical`
  exposes like the default physical camera (6 at 1,000 lux).
- `CameraAttributesPhysical.frustum_focal_length` sets the field of view as a full-frame camera would, with a 24 mm tall
  sensor: 35 mm gives 37.85 degrees vertically, 50 mm gives 26.99 degrees, and `Camera3D.fov` is overwritten. There is no
  sensor size setting. `frustum_focus_distance` is where depth of field is sharp.

Auto exposure: `CameraAttributes.auto_exposure_enabled`, with `auto_exposure_scale` (0.4) and `auto_exposure_speed` (0.5),
between `CameraAttributesPractical.auto_exposure_min_sensitivity` and `auto_exposure_max_sensitivity` (0 and 800), or
`CameraAttributesPhysical.auto_exposure_min_exposure_value` and `auto_exposure_max_exposure_value` (EV100 -8 and 10).
Not measured here: it adapts over time, so check it with `shot` after the frames it needs.

## 4. Glow, grading and LUTs

Glow (bloom): `Environment.glow_enabled`, then `glow_intensity` (0.3), `glow_strength` (1.0), `glow_bloom` (0), `glow_blend_mode`
(screen), and `glow_hdr_threshold` (1.0: scene values above it glow).
A 12-pixel card of scene value 4 on black, at Godot's defaults, lights the black beside it:

| Pixels from its centre | 8 | 12 | 16 | 24 | 40 |
|---|---|---|---|---|---|
| Forward+ | 70 | 55 | 39 | 15 | 3 |
| Mobile | 39 | 27 | 14 | 3 | 0 |
| Compatibility, emissive | 32 | 25 | 15 | 0 | 0 |
| Compatibility, unshaded `ALBEDO` | 32 | 25 | 15 | 0 | 0 |
| Compatibility, lit | 0 | 0 | 0 | 0 | 0 |

For bloom on every renderer, give what should glow a colour of its own well above the threshold: emission on a lit
material (`emission_enabled`, or `EMISSION` in a shader), `ALBEDO` in an unshaded shader, where `EMISSION` draws nothing.
Compatibility needs the most: a card of 2 did not glow there, one of 4 did, and a card lit to 4 did not either, one lit to
8 did.

Grading: `Environment.adjustment_enabled`, then `adjustment_brightness`, `adjustment_contrast`, `adjustment_saturation`
(0 makes the picture grey) and `adjustment_color_correction`, a LUT, which applies to displayed values after tonemapping,
the same on every renderer:
- 1D: a `GradientTexture1D` maps each channel left (0) to right (1). One from white to black inverts the picture.
- 3D: a `Texture3D`. Start from the kit's neutral LUT, `neutral_lut_32.png` (32 slices of 32 by 32, side by side: blue
  across the slices, red across each slice, green down), grade a screenshot in an image editor, apply the same adjustments
  to the LUT image, and import it as a 3D texture: Import dock, Import As `Texture3D`, Slices Horizontal 32, Vertical 1
  Compress Mode Lossless, Mipmaps off (`importer="3d_texture"`, `slices/horizontal=32`, `compress/mode=0`,
  `mipmaps/generate=false`): the defaults, lossy with mipmaps, shift colours. Godot samples a LUT without a half-texel
  offset, so a neutral LUT of N slices moves each channel by (v - 0.5) / (N - 1): for the kit's 32, measured, up to 4 of
  255 at black and white.
- White balance is a grading adjustment: multiply by a colour (the full-screen grade's `tint` in `SKILL.md` §2), or bake it
  into the LUT.

## 5. Anti-aliasing and resolution

On a white card turned 10 degrees on black, each of these softened the staircase where §1 says yes:
- MSAA (`Viewport.msaa_3d`, `rendering/anti_aliasing/quality/msaa_3d`): geometry edges only, costs memory and fill; the
  only one Compatibility has. `msaa_2d` for 2D.
- FXAA and SMAA (`Viewport.screen_space_aa`): a filter on the finished picture, so they also soften edges inside
  textures and shaders (Godot's documentation; the test measures the edge only); SMAA's edge threshold is `rendering/anti_aliasing/quality/smaa_edge_detection_threshold` (0.05).
- TAA (`Viewport.use_taa`): blends each pixel with the last frames, moved along motion vectors. Things that move without
  motion vectors (particles, scrolling UV shaders, a texture animated by a script) smear behind themselves (Godot's documentation, not measured here).
- `Viewport.scaling_3d_scale` renders the 3D world at a fraction of the window (0.5 is a quarter of the pixels) and
  stretches it; the UI stays sharp. `Viewport.scaling_3d_mode`: bilinear and nearest everywhere, FSR 1.0 (an upscale with
  its own sharpening, `fsr_sharpness` 0.2) and FSR 2.2 (temporal, like TAA, with its smearing) on Forward+ only, MetalFX spatial and
  temporal on macOS and iOS only (`rendering/scaling_3d/mode.macos`, `mode.ios`).

Dynamic resolution: `dynamic_resolution.gd` (or `DynamicResolution.cs`) in the templates lowers `scaling_3d_scale` by 0.05
when the GPU time Godot measures for the viewport averages over the budget for a window of 30 frames, down to 0.5, and
raises it when the average is under 80% of the budget. On a GPU whose cost grows with the pixels it settles: 25 ms at full
scale against a 16.6 ms budget goes 1.0, 0.95, 0.9, 0.85, 0.8 and stays at 0.8, and from 0.5 climbs to 0.75 and stays; a
light scene climbs back to 1.0. Set outside those limits (by a settings menu), it never steps against the budget. It reads
GPU time, not frame time, and that includes the UI and the screen shaders of §6: a frame slowed by scripts does not get
sharper at a lower scale. The GDScript node is tested live on all three renderers; the C# twin by unit tests of its steps.

## 6. Screen shaders for what Godot does not have

Each is a `canvas_item` shader for a `ColorRect` covering the screen (anchors full rect, mouse filter Ignore) in a
`CanvasLayer`: layer -1 shades the 3D world and leaves the UI on layers 0 and up alone. One layer per effect
(-3, -2, -1): two in one layer both read the picture from before either, so only the last shows (measured: the vignette
is lost). They work on every renderer. On a mid-grey screen (127):

| Template | What it does, measured |
|---|---|
| `vignette.gdshader` | `strength` 0.35 leaves the corners at 65% (about 83), nothing changes inside `radius` 0.5 (127); round on any aspect ratio |
| `film_grain.gdshader` | `amount` 0.04 is the standard deviation on mid grey (0.04, mean unchanged within 1); `midtone_response` 0.6 gives less in the dark (0.029 at 39); `rate` 24 new grain patterns a second, 0 holds one still |
| `chromatic_aberration.gdshader` | `pixels` 4: at three quarters of the width red moves 2 pixels outward and blue 2 inward, green stays |
| `sharpen.gdshader` | `amount` 0.5: a flat area unchanged, the edge of a 127 line rises to 143 |

Their cost is one full-screen pass each, a few texture reads per pixel; measure it with `bench` on the target GPU with
and without the layer (`SKILL.md` §3). Only Godot's `fsr_sharpness` sharpens without a shader.

## 7. Compositor effects

A `Compositor` resource on the Camera3D (`Camera3D.compositor`) or the WorldEnvironment holds `CompositorEffect`s: scripts
whose `_render_callback` runs inside Godot's frame with the scene's buffers (`RenderSceneBuffersRD`), to run compute shaders
on them. Tested: the callback runs every frame with the colour buffer under Forward+ and Mobile, never under
Compatibility. Per-object motion blur, lens flare and anamorphic streaks, and local exposure are built this way; the kit
has not built them yet (they need a GPU to measure: `docs/roadmap.md`).

## 8. Not in Godot 4.8

| Wanted | Nearest in Godot |
|---|---|
| DLSS, XeSS, frame generation | FSR 2.2 (Forward+). Each needs its vendor's SDK under the vendor's licence, linked through a GDExtension; the kit has not checked one |
| TSR (Unreal's temporal upscaler) | FSR 2.2 |
| A cine camera (lens presets, film back) | CameraAttributesPhysical (§3), a 24 mm tall sensor |
| Motion blur, lens flare, local exposure | a Compositor effect (§7) |
| Vignette, film grain, chromatic aberration, sharpening | the screen shaders (§6) |
| Lens distortion | extend `chromatic_aberration.gdshader`: move all three channels by the same radial offset |
