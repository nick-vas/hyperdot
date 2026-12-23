# Art consistency checks: design

**Status: built** (steps 1 to 4 of section 10: #344, #345, #346, #348, #349, #350). This note settled how the art checks in
issues #328 to #339, #342 and #343 fit together before they were built (tracked in #340), and now describes them. Where an issue and this note disagree, this note wins; each issue has its
own review comment for the details only it needs. The research behind the art skills is in [art.md](art.md).

Drift in a game's look comes from several places at once: asset packs from different artists, art made by agents, each
level lit and graded on its own, UI made separately, mixed filtering or scale, and placeholders that ship. The checks below
meet each of these at a different stage (files, imports, screenshots, the plan), so they have to agree on what the rules
are, where they live and when they bite.

## 1. Where rules live

`docs/STYLE.md` (template `ci/godot/templates/STYLE.md`) is already read by tools: the `Resolutions:` line by `shot` and
`doctor`, the Palette table by `shot`'s palette check (`Read-StylePalette`, `ci/godot/lib/Palette.ps1`). The new checks add
`art.json` next to `project.godot`, and one key to `architecture.json`. One decision lives in one place:

| STYLE.md: what the user decides, in words they read | art.json: where to look and how strictly |
|---|---|
| Palette, with groups and named ramp steps (section 2) | Asset classes and their globs (section 3) |
| Type: role, font file, size, line spacing (#334) | Which palette group each scene uses |
| Grading: allowed values of the look's settings (section 2) | The palette tolerance |
| Value, saturation and light rules, in prose | Exceptions, and checks turned off |
| Choices: every decision, dated (#328) | The lineup scene and the reference object |
| Shapes: the boxes the UI may draw (#423) | Which folder holds icons (`"icons": true`) |
| Icons: one meaning per icon (#423) | |

`architecture.json` already carries lists as well as rule severities (`maxAutoloads`, the `simulation` folders), so the
files allowed to hold colour literals go there, beside `simulation`: `"colourOwner": ["style/colours.gd"]` (section 5).

When `/look` promotes a Choice into a rule (#328), the value goes into STYLE.md (a palette row, a Grading row) and only its
scope, if it needs one, into `art.json`. The user reviews one document; tools read all three.

## 2. The STYLE.md tables

The Palette, Grading and Type tables keep working without the new columns: a table without a Group column is one group, `default`.

**Palette** (#343). A Group column, and ramps as rows whose Role is `ramp`, with each shade named in its cell:

| Group | Role | Colour | On Background | Use |
|---|---|---|---|---|
| UI | Background | #1E1E24 | | |
| UI | Text | #F2F2F2 | 14.8:1 | |
| World area 1 | ramp | Dark #1A1410 Shadow #3B2E26 Mid #6E5A4A Light #B39A80 Highlight #EFE2CF | | stone and earth |
| World area 1 | Danger | #E0533A | | hazards |

- The group `UI` applies to every screen; every other group applies to the scenes `art.json` maps to it.
- Shade names are the words before each colour, in order. A ramp cell without names gets `1, 2, 3, …`.
- `Read-StylePalette` keeps returning every colour as one flat list, which is all `shot` needs when there are no groups.
  A second function, `Read-StylePaletteRows`, returns rows (group, role, named colours, use) for the checks that need
  groups or names.

**Grading** (#343 adds it to the template). One row per setting a check compares, by group:

| Group | Setting | Allowed | Why |
|---|---|---|---|
| default | Environment.tonemap_mode | one of filmic, aces | one tonemapper |
| default | Environment.tonemap_exposure | 0.9 to 1.1 | one exposure across levels |
| default | Environment.glow_enabled | on | the bloom is part of the look |
| World area 1 | DirectionalLight3D.light_color | group World area 1 | the key light comes from the ramp |
| World area 1 | DirectionalLight3D.elevation | 25 to 40 | the sun stays low in this area |
| default | Shader:grade.vignette | 0.5 to 0.7 | |

- Setting: `<Godot class>.<property>`, or `Shader:<shader file name>.<uniform>` for a full-screen shader. Besides
  Environment, camera attributes, lights and CanvasModulate, a row can name `LightmapGI`, `VoxelGI` or `ReflectionProbe`,
  `PhysicalSkyMaterial`, `PanoramaSkyMaterial`, `ProceduralSkyMaterial` or `SkyMaterial` (any of them: the sky's
  material), `FogVolume` (each visible one, its `shape` with its `FogMaterial`'s `density`, `albedo`,
  `emission`, `height_falloff` and `edge_fade`; `FogVolume.count` is how many; #411), and `Project.<name>` for the project's rendering settings (#407, #408): `use_physical_light_units`,
  `contact_shadow`, `contact_shadow_length`, `directional_shadow_size`, `directional_soft_shadow_quality`,
  `positional_shadow_atlas_size`, `positional_soft_shadow_quality`, `specular_occlusion`, `roughness_limiter`,
  `roughness_limiter_amount`, `roughness_limiter_limit`, `reflection_atlas_size` and `reflection_atlas_count` (the
  value under `[rendering]`, not a `.mobile` override), and for anti-aliasing and resolution (#414) `msaa_3d`,
  `msaa_2d`, `screen_space_aa`, `use_taa`, `use_debanding`, `scaling_3d_mode`, `scaling_3d_scale` and `fsr_sharpness`,
  which `shot` records as the 3D view has them (a settings menu or the dynamic resolution template changes the
  viewport's own). Camera attributes (#414) cover `CameraAttributesPractical`'s depth of field and auto exposure and
  `CameraAttributesPhysical`'s aperture, shutter, focal length and focus; the Environment's AgX white and contrast and its
  glow values; and `Environment.adjustment_color_correction`, the LUT, by its `res://` path (`one of
  res://grade/warm.png`). Unwritten values are Godot's defaults, a class's own over its
  family's: a SpotLight3D's `shadow_bias` is 0.03 where a DirectionalLight3D's is 0.1. Enums go by the name `shot`
  records, the editor's label in lower case with its note: `pssm 4 splits (slow)`, `once (fast)`, `soft low (fast)`. A DirectionalLight3D also has `elevation` and `azimuth`:
  the angle of the direction its light comes from above the horizon, and its bearing (0 toward -Z, 90 toward +X), in
  degrees, so a row holds the key light's direction across the levels of a group. Both are read through the parents'
  transforms (a sun under a turned rig) up to a parent that is not a Node3D or a `top_level` node, as `shot` reads the
  global transform; straight up or down the azimuth is 0. `light_temperature` and the lux and lumen values count only
  with physical light units on (the temperature then defaults to 6500 K), as Godot applies them. An
  azimuth wraps at 360: a sun near bearing 0 cannot be held by one `a to b` row, so turn the scene or leave azimuth out.
  A `Project` row is reported once, at `project.godot`.
- Allowed: `a to b` (numbers), `one of x, y`, `on` / `off`, a `#RRGGBB`, or `group <name>` (the colour must be in that
  palette group).
- #330 checks the values written in scenes and `.tres` files against this table; #342 checks the values in effect when
  `shot` takes a picture. Both read the same rows.

**Shapes** (#423). One shape language for the UI's boxes, because the largest source of mixed shapes is a box nobody wrote:
Godot 4.8's default theme rounds most of its boxes, with anti-aliasing on (measured with `ThemeDB.get_default_theme()`):
radius 3 for Button, Panel, PanelContainer, LineEdit, TextEdit, ItemList, Tree, TabContainer, PopupMenu, PopupPanel and
TooltipPanel and their focus boxes, 4 for the sliders, 6 for ProgressBar and 10 for the scroll bars. So a game without a
project Theme rounds every one of those it did not style.

| Style | Box | Corner radius | Border | Shadow | Anti-aliasing | Textures | Why |
|---|---|---|---|---|---|---|---|
| * | StyleBoxFlat | 0 | 0 to 2 | 0 | off | | pixel-ruled boxes |
| PanelContainer/panel | StyleBoxTexture | | | | | res://ui/frames/*.png | nine-patch frames |

- Style: the Control class and style name as the theme names them (`Button/normal`, `TabContainer/tab_selected`), a class
  for all its styles (`Button`), `*/<name>`, or `*`. A row naming a class also covers its subclasses (a `Button` row holds
  OptionButton and CheckBox where no row names them), as a Theme's entries do; a theme type variation counts as its own
  name and as its base type.
  The most specific row applies to each use of a box: the row naming the type Godot looks at first (the variation, then
  the class, then its parent classes), and between two rows for one type the one with the style name; then `*`.
- Box: the kinds allowed (`StyleBoxFlat`, `StyleBoxTexture`). `StyleBoxEmpty` draws nothing and `StyleBoxLine` is a
  separator's line, so neither is judged.
- Corner radius, Border (each corner and side) and Shadow (`shadow_size`, 0 when its colour is transparent): pixels, `2`
  or `0 to 4`. Anti-aliasing: `on` or `off`, judged only on a box with a rounded corner or a skew, the only boxes Godot
  draws it on (`style_box_flat.cpp`: `aa_on = (rounded_corners || !skew.is_zero_approx()) && anti_aliased`). Textures:
  globs a `StyleBoxTexture`'s texture must match (an embedded `AtlasTexture` as its sheet). An empty cell is not judged.
- The art runner reads every `StyleBoxFlat`, `StyleBoxTexture` and other StyleBox in the scenes and resources, with the
  ways the files use it (a Theme's `Button/styles/normal`, a node's `theme_override_styles/normal`), and judges it with
  Godot's defaults where a value is unwritten. With Godot, `tools/styles.gd` also loads each scene that has a Control (read
  from its SceneState, without instantiating the others), adds it to the tree so themes propagate, and records the box each
  Control and Window the scene owns draws for each style name of its class, parent classes and type variation, with where
  it came from: a file (its resource path, `res://ui/theme.tres::StyleBoxFlat_x` for an embedded one), Godot's default
  theme, or code. A PopupPanel or dialog is judged by its own class (`PopupPanel/panel`), not by the internal Panel it
  makes; a Control with a tooltip adds the panel of a PopupPanel of variation `TooltipPanel` put under it, as Godot does
  when the tooltip shows, so its parents' Themes count. Styles a node never draws are left out: a focus box on a Control
  that cannot take focus (every Label, by default), a ScrollContainer's focus without `draw_focus_border`, and the window
  border of a borderless Window (every popup). A box from a Theme under `addons/` or `tests/` is skipped. A box local
  to the scene (`resource_local_to_scene`) is a copy without a path, so only its section is judged. A box from a file is
  reported at its section; one from the default theme at the first node that draws it (scenes in path order), once per
  class, row and problem (`Button/hover, pressed, disabled, focus come from Godot's default theme…; also in 3 other
  scene(s)`). Without Godot a note says the default theme was not judged. A box that code puts on a node made in code is
  not seen.
- `override` covers `theme_override_styles/*` too: a box set on one node is the same drift as a local colour or font.

**Icons** (#423). One meaning per icon and one icon per meaning:

| Meaning | Icon | Use |
|---|---|---|
| Health | res://ui/icons/heart.png, res://ui/icons/heart_empty.png | full and empty |
| Armour | res://ui/icons/sheet.png [0, 0, 16, 16] | |

- Icon: the meaning's files, each an image, an `AtlasTexture` `.tres` (the same as its sheet and region), or a sheet and its
  region in pixels `[x, y, width, height]`. Variants of one meaning go in its one row and are not two icons.
- Icons are the files of a class with `"icons": true` in `art.json`; portraits and backgrounds in a TextureRect are other
  classes and are not judged. Without such a class only the table itself is checked.
- The `icons` rule reports an icon under two meanings, a meaning in two rows, a listed file that does not exist or a region
  outside its PNG; and an icon of the class used but not listed: `texture` and `icon` on a node (TextureRect, Sprite2D,
  Button), `texture_*` (TextureButton), `theme_override_icons/*`, a Theme's `Type/icons/name`, and `res://` path literals in
  `.gd` and `.cs` files (a file's path in double or single quotes; a folder path joined to a name later and a format string such as
  `"res://ui/icons/%s.png"` or `$"res://ui/icons/{name}.png"` are not seen), as
  the colour check finds `Color(…)`. Whether each use carries the right meaning still needs a
  person; the table makes the meaning written down so a review can compare against it.

**Choices** (#328, #336). Dated lines, newest first. The style pick is written as

    - 2026-12-01, style target: direction B (warm rim light, flat shading); A was too busy at 1280x800.

## 3. art.json

Every key is optional. Paths and globs are relative to the project folder; a leading `res://` is accepted and removed, as
in `architecture.json`.

```json
{
  "style": "pixel",
  "tolerance": 3,
  "groups": { "levels/area1/**": "World area 1", "levels/area2/**": "World area 2" },
  "classes": {
    "characters": { "glob": "art/characters/**", "lineup": true, "grid": 16, "palette": true,
                    "import": { "mipmaps": false, "compress": "lossless", "maxSize": 512 } },
    "props3d":    { "glob": "models/props/**", "texelDensity": [256, 512], "maxTriangles": 4000 }
  },
  "lineup": "style/lineup.tscn",
  "reference": { "scene": "props/door.tscn", "height": 2.1 },
  "checks": { "sources": false },
  "exceptions": { "wholeScale": ["levels/parallax/**"], "palette": ["ui/legacy/**"], "source": ["art/imported/**"] },
  "strict": false
}
```

- **`style`**: `pixel` fills in the defaults `doctor` already checks for pixel art (section 6).
- **`tolerance`**: the CIEDE2000 tolerance for every palette check, the art runner's and `shot`'s. `shot -PaletteTolerance`
  overrides it for one run. Default 3, as today.
- **`groups`**: scene glob to palette group. A scene in no glob is checked against `UI` plus `default`. A Theme `.tres`
  belongs to no scene, so it is checked against `UI` plus the groups of every scene that uses it, found from their
  `ext_resource` lines. The project Theme (`gui/theme/custom`, by path or uid) is used by every scene. A scene instanced
  in another counts by its own path, and a resource only code loads (`preload`) is checked against `UI` plus `default`.
- **`classes`**: a glob and the rules for its files. Each rule applies to the files it can judge, so one class can hold
  sprites and scenes: `grid`, `palette` and `import` judge images (`palette` and `grid` PNGs only); `lineup`,
  `texelDensity`, `maxTriangles` and `height` judge scenes and models (`.tscn`, `.scn`, `.glb`, `.gltf`, `.blend`, `.fbx`,
  and `.obj`, which Godot imports as a mesh); `icons` marks the class whose files are icons (section 2). A rule a class
  does not name is off for it.
- **`lineup`**: the game's own lineup scene (#337). Every scene or model of a `"lineup": true` class must be instanced in it.
- **`reference`**: the object other 3D scales are compared with (#339).
- **`checks`**: a check runs when what it needs exists (a Palette table for colours, a Type table for fonts, a Shapes
  table for shapes, an Icons table for icons, a `lineup` key for the lineup, classes with the rule for the rest). `checks`
  only turns one off: `colours`, `fonts`, `lineup`, `imports`, `sources`, `environment`, `budgets`, `materials`, `albedo`,
  `shapes`, `icons`, and `textures` (the texture inventory, section 6). A node's theme override goes with its kind:
  colours, fonts or shapes.
- **`exceptions`**: globs a rule skips, by rule name (`palette` for colours in scenes and resources, `source` for source
  images, `wholeScale`, `import`, `filter`, `font`, `override`, `shape`, `icons`, `environment`, `budget`, `density`, `scale`, `material`, `albedo`, `lineup`). A name that is no rule is a
  problem, so a typo does not silently do nothing.
- **`strict`**: only for a game without `plan.json` (section 5).
- **`foreground`**: the node group `shot` measures against its surround (#333; default `hyperdot_foreground`).

The art runner runs when `art.json` exists, like `juice`, `layout` and `textsize`. `/look` writes `{}` when it writes
STYLE.md, which turns on the checks the tables allow, and `doctor` says once when STYLE.md has a palette but there is no
`art.json`.

## 4. Where two issues must agree

- **The Choices line (#328 and #336).** The vertical-slice gate's new `style` check passes when the Palette table has
  colours and Choices has a line `- <date>, style target: …` whose date parses and is not in the future. The template's
  `yyyy-mm-dd` example, and any other dated Choice, do not pass it.
- **Value histograms (#338).** Each picture's L*, chroma and hue histograms are in `shots[].values`; within each palette
  group of three screens or more, `shot` names the screen furthest from the others in value and chroma. Data for the
  verifier, never a gate.
- **One picture pass (#333 and #338).** `shot` decodes each picture once in C# (`PngImage`, `ColorMath` in
  `ci/godot/tools/Palette.cs`) and, in that one pass, runs the palette check when there is a palette, fills the histograms
  (#338) and writes the greyscale picture when `-ColorVision achroma` asks for it. The pass runs whenever any of the three is
  wanted; today the palette check is skipped without a palette (`Measure.ps1`), and the other two must not depend on that.
  All three use CIE L*. `shot.gd` keeps simulating protan, deutan and tritan; `achroma` is the one kind made after the
  picture is saved.
- **Files and screenshots (#329 and `shot`).** The colour inventory maps each colour to the files that set it, so when
  `shot` reports an off-palette colour, the finding names where it is set.
- **Groups everywhere (#343).** `shot`, the art runner, the palette files (#332) and the histograms (#338) all read groups
  from `Read-StylePaletteRows` and the scene mapping from `art.json`. The histograms compare a screen with the other
  screens of its group, since areas are meant to differ.

## 5. Gaps the issues leave, closed here

- **Colours in code** (#332). A new `architecture` rule, `colour-literal`, warns about colour literals in `.gd` and `.cs`
  (`Color(…)`, `new Color(…)`, `Color("#…")`) outside the files that own colour: the classes `palette` writes, and
  `architecture.json`'s `colourOwner` list.
- **When findings bite** (#336, #329). Art findings are warnings until the art lock. The art runner reads `plan.json`: once
  the `beta.artlock` gate is done, its warnings are failures, and `plan -Do reopen -Id beta.artlock` turns them back into
  warnings. There is no flag to keep in step with the plan. A game without `plan.json` sets `"strict": true` in `art.json`
  instead; with a plan, `strict` is ignored and `doctor` says so.
- **Who acts on them** (#329). `ci/godot/workflow.json`'s triggers read only run history (`never-run`, `failed-last`,
  `files-newer`, `older-than`, in `Workflow.ps1`), and `status` prints every rule as a kit command. So: the test run's
  history line records each runner's warning count; a new trigger, `runner-warnings` (with `"runner": "art"`), fires when the
  latest run had some; and a rule may name a `"skill": "look"` instead of a command, which `status` prints as `/look` (and
  `suggestedCommands[].skill` in JSON).

## 6. Practical limits

- **Skill size.** `asset-pipeline` is at 13,954 of the 16,384 bytes `Test-Skills` allows, so the golden set and lineup
  recipe (#337) goes into `look` (5,649 bytes), which also owns approving a new lineup; `asset-pipeline` gets a pointer.
- **Reusing the pixel-art check** (#331). `Get-PixelArtImportReport` (`ci/godot/lib/Assets.ps1`) returns at once unless
  `project.godot` sets nearest filtering, and then reads every import. It is split in two: `Test-PixelArtProject` (the
  project-wide test) and `Get-TextureImportProblems` (a list of `.import` files and the rules to hold them to). `doctor`
  calls both for the whole project, as today; the art runner calls the second per class, with the pixel defaults when
  `"style": "pixel"`.
- **Filtering.** In Godot 4 texture filtering is set in `project.godot` and on each node (`texture_filter`), not in
  `.import` files, so a class's filter rule reads scenes. The nodes it sees draw through `texture` (Sprite2D, TextureRect,
  NinePatchRect, Sprite3D), `texture_normal` and the other TextureButton and TextureProgressBar textures,
  `sprite_frames` (AnimatedSprite2D) and `tile_set` (TileMapLayer), directly or through a resource or sub-resource. The
  filter is worked out as Godot does: the node's own, else its parent's through CanvasItems only (a CanvasLayer, a plain
  Node or `top_level` ends the chain at the viewport's default: a SubViewport's, else the project's), across every scene
  that instances this one, each giving its own answer. Sprite3D uses its own numbering and inherits nothing. A
  StyleBoxTexture in a Theme is not followed.
- **Import rules** (#331). A class's `"import"` takes `mipmaps` (true or false), `detect3d` (false: a texture used in 3D
  is not switched to VRAM compression), `compress` (one or a list of `lossless`, `lossy`, `vram`, `vram-uncompressed`,
  `basis`), `maxSize` (the imported size in pixels: a PNG's own size, capped by `process/size_limit`; other formats only
  through the limit) and `filter` (`nearest` or `linear`); `null` takes a rule away. It judges `.png`, `.webp`, `.jpg`,
  `.jpeg`, `.svg`, `.tga` and `.bmp` files. `"style": "pixel"` gives every class doctor's pixel-art rules and `nearest`,
  which its own `"import"` can change or take away, and checks `[importer_defaults]` in `project.godot`.
- **Speed.** The art runner runs with every `test`. Reading scenes is fast; decoding hundreds of PNGs (#335) is not.
  Results are cached per file (path, size, modification time, and the palette and tolerance it was checked against) in
  `.godot/hyperdot-art-cache.json`. Measured on 300 generated 64x64 sprites in one class: 0.86 s cold (a fresh CI
  checkout) and 0.32 s warm, scenes included.
- **Source images** (#335). A class's `"palette"` is `true` (the image's group when a `"groups"` glob matches its path,
  else every colour of the table: sprites usually live apart from the scenes the groups map, so name the group to hold a
  class to one) or a group's name (that group and `UI`; a name the table lacks is a finding); `"grid"` is in pixels, and the image's width and height
  must be multiples of it (a sheet of grid-sized frames passes). Only PNGs are decoded. Fully transparent pixels are not
  looked at; semi-transparent ones are reported in a pixel-art style; only opaque pixels are matched, with no blend class.
  `Palette.cs` reads `tRNS` (palette and colour-key transparency), and an interlaced PNG is a finding. In a pixel-art
  style, a Sprite2D, AnimatedSprite2D or TileMapLayer whose `scale` is not whole numbers is reported, except under
  `exceptions.wholeScale`. `"checks": { "sources": false }` turns both off. Results that depend only on the file (its
  pixels, or a fault in it such as interlacing) are cached; an error that is not the file's (a file locked while it is
  saved) is reported once and tried again next run. The cache key includes a hash of `Palette.cs`, so a fix to the
  decoder re-reads every image.
- **3D** (#339). Every scene or model (`.tscn`, `.scn`, `.glb`, `.gltf`, `.blend`, `.fbx`, `.obj`) of a class with
  `"maxTriangles"`, `"texelDensity"` (`[low, high]` texture pixels per metre) or `"height"` (`[low, high]` metres), and the
  `"reference"` object, is measured in a headless Godot (`tools/meshes.gd`) over its visible MeshInstance3Ds,
  MultiMeshInstance3Ds (mesh times instances) and root CSG shapes: triangles (lists and strips; lines and points are not
  triangles) and materials, the height of the transformed vertices, and per textured surface (a BaseMaterial3D's albedo
  texture; a ShaderMaterial's textures are not read) sqrt(UV area x albedo pixels / world area). A model that cannot be
  measured (it frees itself, does not load, or Godot ends before it) is a finding under its class's rule. The reference's measured height
  against the one `art.json` gives is the scale of the scene units: more than 10% off the given height is a finding, and
  every height is judged at that ratio; a reference that does not exist or has no mesh is a finding, and heights are then
  judged unscaled. It runs only when a class or the reference asks for it, and needs Godot (the `test` command sets
  it up).
- **Materials** (#409). Every StandardMaterial3D and ORMMaterial3D written in a scene or resource (a `[resource]` or
  `[sub_resource]`), with the textures it loads by `ExtResource`. The `material` rule (check `materials`) reports:
  a texture in a slot whose feature flag is off (`normal_texture` without `normal_enabled = true`, and the same for
  emission, rim, clearcoat, anisotropy, ambient occlusion, height, subsurface scattering and transmittance, backlight,
  refraction, bent normals and the detail textures), which Godot never samples; a texture in a normal slot (`normal_texture`,
  `detail_normal`, `bent_normal_texture`) whose name says colour (`_albedo`, `_basecolor`, `_diffuse`, `_col`...; a
  resolution suffix such as `_2k` is allowed) or whose pixels are not tangent-space normals (under 80% decode to unit vectors
  facing out, every pixel whatever its alpha, with a two-channel map's blue 0 accepted: a colour image or a height map), and
  a normal map in a colour slot (`albedo_texture`, `detail_albedo`, `emission_texture`) by its name (`_n`, `_nrm`,
  `_normal`...) or its pixels; on the image, once, a normal map compressed for VRAM (`vram`, `basis`) without
  `compress/normal_map=1`, a colour texture imported as a normal map, and a texture imported without mipmaps that a material
  samples with mipmap filtering (its `texture_filter` is not 0 or 1; a class whose `"import"` says `"mipmaps": false`
  is left alone); and a constant `metallic` between 0.1 and 0.9 with no metallic or ORM texture. Godot's Detect settings
  (normal map, 3D) change an import only when the editor sees the texture assigned in the inspector: in Godot 4.8, a
  material written as text and then run, opened in the editor, or opened with its scene left the `.import` untouched
  (normal map on Detect, no mipmaps), so a project an agent writes keeps the 2D defaults until someone sets them.
  The `albedo` rule (check `albedo`) holds the albedo (`albedo_color`, or the median of the albedo texture's opaque
  pixels times it) to real opaque surfaces from [Physically Based](https://physicallybased.info/), measured as the sRGB
  encoding of Rec. 709 luminance: 39 (charcoal) to 239 (whiteboard) for non-metals, so under 30 or over 240 is a finding,
  and 163 (silicon) to 253 (silver) for metals (`metallic` 0.5 or more), so under 160 is one. It skips unshaded,
  emissive, refracting, vertex-coloured and translucent (alpha under 0.9) materials, those with a metallic or ORM texture and
  a `metallic` above 0 (with 0 the texture cannot make it metal, so it is judged as a non-metal), and an
  `albedo_color` left at Godot's default. A stylised game whose albedos are a choice turns it off with
  `"checks": { "albedo": false }`. Only PNGs are decoded (`Palette.cs`, at most 65,536 pixels each on a grid), cached in
  `.godot/hyperdot-material-cache.json`. Not read: ShaderMaterials, materials inside models and
  binary files, pixels of JPG and WebP textures (a note names them, and `art/art-unread.json` lists them all), and whether a
  normal map is OpenGL or DirectX (green up or down), which only looking at it lit tells. The `materials` skill has the
  values and the fixes.
- **The texture inventory** (#459). Not a check: what the project already has, for `look`'s options for one asset and
  `asset-pipeline` to start from before anything new is made. `art/art-textures.json` in the results folder holds:
  - `textures`, every image: `path`, `width` and `height` (PNG), `luma` (the median sRGB luminance, 0-255), `mean` (the
    mean colour), `normalMap` (by the slots that use it; without a use, by its name and pixels), `nearest` (the palette
    colour closest to the mean, with its `name`, `groups` and CIEDE2000 `deltaE`; none for a normal map), `usedBy[]` (each
    `material` and `slot`) and `licence` (the first `assets.json` entry that matches: `licence`, `source`, `author`,
    `entry`).
  - `materials`, every StandardMaterial3D and ORMMaterial3D written as text in a `.tscn`, `.tres` or `.material`: `path`
    (`res://file::id` for one inside a scene), `type`, `line`, `albedoTexture`, `albedoColor`, the `licence` of its albedo
    texture, and `luma`, `mean` and `nearest` of the albedo texture times `albedo_color` (`null` when the texture is not an
    image file, such as a NoiseTexture2D).
  - `unread`, files that hold or may hold more materials but are not parsed: binary `.material`, `.res` and `.scn`
    files, models, and a pack's scenes with a material inside.

  `measured` says whether `luma` and `mean` are known. Only PNGs are measured; other formats, an image that cannot be
  decoded and one with no opaque pixel have `null`. `pending: true` means a later run will measure it: a run decodes images
  it has not cached for at most about 10 s, those materials use first, and a note says how many wait. The cache is the
  material check's (200 noisy 1024x1024 PNGs: 9.8 s cold, 0.65 s warm). A file that cannot be read is a note, never a failed
  run. `"checks": { "textures": false }` leaves the file out.
- **Add-ons and tests.** Every scan skips `addons/` and `tests/`, as the `architecture` runner does: GUT ships its own Themes,
  full of colours that are not the game's. The texture inventory skips `tests/`, `docs/` (reference pictures are not
  the game's to use) and the add-ons with a `plugin.cfg`; it lists an asset pack unpacked under `addons/`.
- **The renderer.** Without Vulkan (a cloud session, most CI runners) Godot falls back to Compatibility, which `shot` reports
  as `renderer.fallbackFromVulkan`. A grade judged there may not be what Forward+ or Mobile shows. Every grading check warns
  when its pictures came from a fallback, and a grading decision is made on pictures from the game's own renderer.
- **Texture effects.** Hatching, grain, posterise and dithering scatter small off-ramp pixels. `shot`'s palette check
  already counts those apart (`scattered`, not `off`); a style built on such effects reads that number as its noise.

## 7. Looks built in code

Everything above reads files. Some games build their look at runtime instead: palette swatches, lights, fog and a
full-screen grade set in C# and in a canvas shader. In a real case, colours were set in several places in code, and
a grade preset overrode values set elsewhere, so edits had no effect and new colours got multipliers to survive the grade.
Static checks see none of that. What the kit does for such a game:

- **The values written (#330).** The `art` runner assembles each scene as Godot does (the scene it inherits, its own
  overrides, the scenes it instances) and reads what `shot` would record: the Environment its WorldEnvironment or
  Camera3D loads (a shared `.tres`, one embedded, or for a 3D level without one the project default), camera attributes,
  visible lights and CanvasModulate, and shader materials on Controls anchored to the whole screen (with the uniform
  defaults the `.gdshader` declares). It fills in Godot's defaults for what a file leaves out, names enums as `shot` does,
  and compares them with the Grading rows of the scene's group: a value outside its row is reported at the line that
  writes it, and a value differing between levels of one group at its row. A level is a scene no other scene instances
  and that has an Environment, so a prop's light or a shared environment scene is checked where it is used but is not a
  level. A level of a group with Environment rows that embeds its own Environment is reported. Rows no scene file sets,
  and enums written as numbers it cannot name, are listed in the log.
- **The values that win (#342).** `shot` records, per picture, the Environment, the lights and the uniforms of full-screen
  shaders in effect when it was taken (`<name>.look.json`, `shots[].look`), and compares them with the Grading table. A
  game's own style data (a class of per-area values) shows only once it reaches one of those objects. A value edited where it
  reads as the setting while something else wins shows up at once.
- **One owner of colour.** The `colour-literal` rule with the game's colour function in `colourOwner` keeps colour literals
  from coming back after a refactor.
- **Swatches from STYLE.md.** With named ramp steps, `palette` (#332) writes the ramps as code, so the game derives fog and
  light from them and needs no test that code and STYLE.md agree.
- **Deciding.** An open style question, such as whether highlight colours keep their hue through the grade, is a `/look`
  decide-mode choice (#328): both versions rendered, in greyscale too (#333), one picked and logged.

What stays the game's: the decision to put colour in one function. The kit checks that it stays there.

## 8. Commands

- **`palette`** (#332) writes, from the Palette table: one `.gpl` per group (GIMP's format, which Aseprite opens too), a
  `.hex` per group (Lospec's), and a C# `Palette` class and a GDScript `class_name Palette` script with one nested class per
  group (`Palette.Area1.DARK` in GDScript, whose constants are CONSTANT_CASE; `Palette.Area1.Dark` in C#). A group named
  like a Godot class (`ci/godot/godot-names.txt`, written from the kit's Godot by `ci/godot/tools/Update-GodotNames.ps1`, which the canary runs after a Godot update and which keeps older Godots' names) or one of the game's own classes gets `Colours`
  (`SkyColours`). `-Output` sets the folder. Writing again over unchanged files changes nothing; a file edited by hand is
  reported, not overwritten; a group that left the table has its files removed.
- **`shot -Palette <group>`** (#343) checks the pictures against one group plus `UI`, for a scene `art.json` does not map.
- **`shot -ColorVision achroma`** (#333) adds the greyscale picture.
- **`shot -Options`** (#459) shoots versions of one asset, by a game flag (`-Options floor=a,b,c`) or one scene each
  (`-Options scenes`), and fails an option whose picture is more than 5% off the palette, or whose subject (the
  `hyperdot_subject` group, measured from two frames with and without it) is outside its group's ramp by more than 10 L*,
  under 5% of the frame, or within 3% of another option. Only a run where all pass writes the side-by-side sheet. The
  subject's median L* is rounded down, and what the group causes counts as its pixels (a 3D shadow, glow), as for the
  foreground. The look skill's `options.md` runs it.
- **Standing out** (#333, step two). In a scene where the foreground group draws something, `shot` takes two more frames
  back to back, paused and without temporal antialiasing: with and without what the group draws (lights and occluders
  stay; a 3D shadow goes with its mesh). The pixels that change are the foreground, a ring around them its surround.
  `shots[].foreground` gives their median L* and chroma (whole units, rounded down), the differences and ΔE, and
  `readsByHueAlone` when the foreground is within 10 L* of its surround, also a warning: it reads by hue alone, which is
  lost in greyscale and to colour blindness. A group that draws nothing on screen, or fills it, is a warning too.
  Shaders using `TIME`, nodes that process while paused and glow count as foreground.

## 9. Verified, and not

Checked in Godot 4.7.2 while building: texture filtering is not an import setting (a texture `.import` has no filter
key; nodes carry `texture_filter`, the project `default_texture_filter`; #331); auto-exposure is a `CameraAttributes`
property, recorded from the camera or the world by `shot` (#342) and read from scenes by the art runner (#330); the
Environment, light and enum names and defaults the checks use (from Godot's own property lists, by `tools/shot.gd`);
the generated `palette.gd` loads and `Palette.cs` compiles (#332); and texel density and heights measured from meshes of
known size (#339). In Godot 4.8 (#423): the default theme's Button boxes (radius 3, anti-aliasing on; focus with a 2 px
border), an embedded box's resource path (`res://<file>::<id>`), and the anti-aliasing condition in the 4.8 source. Not
checked here: how colour correction, glow and tonemapping differ between Forward+, Mobile and
Compatibility (section 6; the checks warn when pictures come from the fallback), and that Aseprite opens `.hex` palettes
(#332; `.gpl` is the safe format).

## 10. Order

0. This note, agreed.
1. The STYLE.md tables: the Type table (#334, part one), Palette groups and named steps, and the Grading table, with
   `Read-StylePaletteRows` (#343). Then `/look`'s decide mode (#328), the two plan gates and the `style` check (#336), and
   the picture pass with the greyscale view (#333, step one).
2. The art runner on `art.json` as in section 3: Theme and UI colours with the inventory (#329), fonts (#334, part two),
   the lineup check (#337), strict from the plan, and the `runner-warnings` trigger with the `skill` rule. The values that
   win in `shot` (#342).
3. Import rules (#331, after splitting the pixel-art check) and source PNG checks (#335), on the classes, with `Palette.cs`
   reading alpha and `tRNS`, and the cache.
4. Environment and grading in scenes (#330); the `palette` command and the `colour-literal` rule (#332); histograms per
   group (#338); 3D density, scale and budgets from imported meshes (#339).
