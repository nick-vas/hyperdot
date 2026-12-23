---
name: asset-pipeline
description: Use when bringing art into a Godot game (textures, pixel art, Blender models, fonts, compression, LODs, palettes), when far-away or repeated 3D geometry costs too much (HLOD, impostors, scattered copies, modular kits, culling), when using others' assets and owing them credits or licence notices, or when art looks blurry, smeared or costs too much memory.
---

# The asset pipeline in Godot 4

From source file to what the player sees, and where each asset came from. Sources and tests: `${CLAUDE_PLUGIN_ROOT}/docs/art.md`.
Commit every `.import` file (it holds the import settings and the asset's UID); never commit `.godot/`.
Before adding or generating a texture, see what the project has: `test -Runners art` lists every image and material in
`test-results/art/art-textures.json`, with its luminance, nearest palette colour and `assets.json` licence.

## 1. Textures

| `compress/mode` | Memory | Disk | Use |
|---|---|---|---|
| 0 Lossless | full (4 MB for 1024² RGB) | medium | 2D, UI, pixel art: the 2D default |
| 1 Lossy (WebP) | full, same as Lossless | small | big 2D images where only download size matters |
| 2 VRAM Compressed | about 6 times less | large | 3D textures; never pixel art or UI |
| 4 Basis Universal | about 3 times less | smallest | 3D textures shipped to several platforms |

- Mipmaps (`mipmaps/generate`) cost a third more memory; 3D textures need them, 2D rarely does.
- "Detect 3D" (`detect_3d/compress_to`) switches a texture to VRAM compression with mipmaps the first time the editor sees
  it assigned to a 3D material, and writes that into its `.import` for good. A material written as text never triggers it:
  set 3D textures, and normal maps, as the `materials` skill says. In a 2D game, set it to Disabled in the import defaults.
- VRAM formats: S3TC/BPTC on desktop, ETC2/ASTC on mobile and web; tick `rendering/textures/vram_compression/import_etc2_astc`
  before exporting to phones or the web from a desktop.
- Measure, do not guess: `bench` reports `textureMemoryMB` and `videoMemoryMB`; compare the same scene with each setting.

### Pixel art

Drawing it with an agent: `init -McpAseprite "C:\Program Files\Aseprite"` registers aseprite-mcp (`${CLAUDE_PLUGIN_ROOT}/docs/mcp.md`).
Keep `.aseprite` sources out of `res://`, export PNGs or sheets into the project, and look at each pass with `view_sprite`.

Texture filtering is not an import setting in Godot 4: it is the project's default plus each node's `TextureFilter`.

```ini
[display]
window/size/viewport_width=320
window/size/viewport_height=180
window/stretch/mode="viewport"
window/stretch/scale_mode="integer"
[rendering]
textures/canvas_textures/default_texture_filter=0
2d/snap/snap_2d_transforms_to_pixel=true
```

`default_texture_filter=0` is Nearest. With it, textures stay Lossless with no mipmaps; `doctor` warns about any that are
not, and about stretch settings that make pixels uneven. Snap transforms or vertices to pixels, not both.

**A reusable preset.** Import dock > Preset > Save, or Project Settings > Import Defaults: settings saved there land in
`project.godot` under `[importer_defaults]` and apply to files imported afterwards (reimport older ones):

```ini
[importer_defaults]
texture={
"compress/mode": 0,
"detect_3d/compress_to": 0,
"mipmaps/generate": false
}
```

### Atlases and draw calls

2D batching joins consecutive items that share a texture: 100 sprites from one texture or one atlas drew in 1 call; 10
textures in draw order took 10 calls, and the same 10 interleaved took 100. So pack related sprites into one sheet
(`Sprite2D.RegionRect`, `Hframes`/`Vframes`, or `AtlasTexture` regions) and keep same-texture sprites together in the tree.
Godot's "Texture Atlas" import type misbehaved headless in 4.7.2 (no atlas written, one run hung): pack the sheet in the art
tool or the editor and commit it. Check the result with `bench`: `drawCalls` before and after.

## 2. Blender to glTF to Godot

- glTF 2.0 is the format to use. `.glb` is one binary file; `.gltf` with `.bin` and textures keeps the scene readable as
  text. Godot can import `.blend` directly, but only with Blender installed on every machine and CI runner that imports;
  committing `.glb` avoids that.
- Export headless, for a CI step or a script:

  ```sh
  blender -b art/crate.blend --python-expr "import bpy; bpy.ops.export_scene.gltf(filepath='models/prop_crate_large.glb', export_format='GLB', export_apply=True)"
  ```
  `export_apply` applies modifiers but drops shape keys.
- Names: `char_player`, `char_enemy_grunt`, `env_tree_oak`, `prop_crate_large`, `fx_explosion_small`. Prefix by kind, then
  general to specific, lower case with underscores, so files sort and filter by kind.
- Name suffixes on objects do work at import (case-insensitive, `-`, `_` or `$`): `-col` (mesh plus trimesh collision),
  `-convcol` (convex), `-colonly` (collision only), `-navmesh`, `-occ`, `-rigid`, `-noimp`; `-loop` on animation names.
- Materials: `materials/extract=1` with `materials/extract_path="res://materials"` in the `.glb.import` writes them as `.tres`
  you can edit without the edit being lost on reimport.
- Reimport keeps references because the UID lives in the `.import` file: move or rename a model together with its
  `.import`, always (or in the editor, which does both).

## 3. LODs

- Godot generates LODs for imported meshes by default (`meshes/generate_lods=true`): a 66,048-triangle sphere imported with
  9 levels down to 128 triangles, and drew 2,064 triangles near and 258 far, against 66,048 everywhere with LOD off.
- Tune per object with `GeometryInstance3D.LodBias` (0 forces the lowest level) and globally with
  `Viewport.MeshLodThreshold` (pixels of error allowed; 0 turns LOD off).
- Hand-made LOD0, LOD1, LOD2 of one mesh: sibling meshes with `VisibilityRangeBegin` and `VisibilityRangeEnd` set end
  to end; the margin is hysteresis, or the cross-fade band with `VisibilityRangeFadeMode` on.
- Measure: `bench` reports `primitives`; run it with the camera near and far (`-GameArgs '--camera=far'`), or sweep the
  threshold (`-Sweep lod=0,1,8`, with `-Expect monitor:view/lod_threshold=sweep`: geometry.md section 5).

### Far away and many: HLOD, impostors, scattering, kits, culling

Measured in Godot 4.8, with the templates in `${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/geometry/`:
[geometry.md](geometry.md). The traps it measures:

- A group (a building's parts) swapped for one proxy: each node's range is measured from its own position, so parts
  switch one by one and overlap the proxy. Point the parts' `visibility_parent` at the proxy: the group swaps at once.
- An impostor (`impostor.gd`, `Impostor.cs`) draws a far tree as one quad within 1% of the model's pixels, but shows
  one view from every side: round things only.
- Forward+ merges the draws of copies of one mesh and material but culls each node: 10,000 nodes cost over three times
  the render CPU of one `MultiMeshInstance3D`, and Compatibility draws each. `doctor` notes 100 or more.
- Nanite, GPU-driven rendering, Hi-Z occlusion and virtual texturing are not in Godot; geometry.md says what to use.

## 4. Palettes and fonts

- Pick one palette before drawing, and keep it small: Lospec (lospec.com) lists thousands, each downloadable as `.hex`, `.gpl`
  or a PNG swatch (`https://lospec.com/palette-list/<name>.hex`). No licence is stated for palettes; credit the author anyway.
- Write it into `docs/STYLE.md` (the `look` skill's palette table) with one line on why it fits the game's mood and
  contrast needs (`ui-accessibility`: text and its background at 4.5:1).
- Palette bloat: every new colour needs a reason. Ramps of three to five shades per hue cover most sprites.
- `shot` checks each screenshot against that table (CIEDE2000; anti-aliased edges and blends of two palette colours pass):
  `shots[].palette.offPalettePercent` and `colours[]` name what is off, and `<name>.palette.png` shows it in magenta.
  Gate it in CI with `-MaxOffPalettePercent 1`; lit 3D shading is off-palette by nature, so gate flat-shaded and UI screens.

### Fonts

- **Choose a family drawn for text** (several weights, real italics if you use them, the characters your languages need),
  not a display face, for body, dialogue and menus; a display face is for the logo and title. Two families at most, each
  with a role (`typography`).
- **Check before you import:** the licence lets you embed it in a game (OFL-1.1 does), it has every mark the text uses
  (`’ “ ” – — … × −`, accents; `Font.has_char()`), and its digits are equal-width, or it offers tabular figures for the HUD.
  Record it in `assets.json` like any other asset (below), with its licence file.
- **Compare by eye at the target size:** the same pixel size is not the same apparent size in two fonts. `shot` a
  specimen scene (body paragraph, HUD numbers, a label in capitals, the longest translation) in each candidate.
- **Import settings** (antialiasing, hinting, subpixel positioning, MSDF for scaled or world-space text, fixed size for bitmap
  fonts) and the measured line-spacing and tracking numbers: `typography` and its `godot.md`. Pixel fonts at whole multiples.

## 5. Free libraries, and where each asset came from

| Library | Licence | In `assets.json` |
|---|---|---|
| Kenney (kenney.nl): UI, prototype kits, input prompt glyphs | CC0, no credit needed | `CC0-1.0` |
| GodotShaders (godotshaders.com) | per shader: CC0, MIT or GPL v3 (at the bottom of the post) | `CC0-1.0`, `MIT`, `GPL-3.0-only` |
| OpenGameArt | per asset: CC0, CC-BY, CC-BY-SA, OGA-BY, GPL | as listed (OGA-BY: `OGA-BY-3.0`) |
| Freesound | per sound: CC0, CC-BY, CC-BY-NC | as listed; never BY-NC in a game you sell |
| jsfxr (sfxr.me) | Unlicense; the sounds you make are yours | `own` |
| Sonniss GDC bundles | the bundle's own royalty-free licence (read its License.pdf) | `LicenseRef-Sonniss-GDC` |
| Quaternius (quaternius.com) | its own Quaternius Asset License v1.0 since 2026-08-28: free in commercial games, no credit, no reselling the assets as assets; older downloads may be CC0, check the file | `LicenseRef-Quaternius-QAL-1.0` (`CC0-1.0` only for a CC0 download) |
| Poly Haven (polyhaven.com): HDRIs, textures, models | CC0 | `CC0-1.0` |
| game-icons.net | CC BY 3.0: credit the author in the game | `CC-BY-3.0` |

Every file that did not start in the project gets an entry in `assets.json`, with its source and licence, as soon as it is
added (format in `docs/reference.md`). `doctor` warns about files without one, non-commercial and GPL licences, and counts
the credits owed; build the credits screen from the same file (section 6). Work made for the game by a contractor or a co-founder is
`"source": "commissioned"` with `agreement`, `rights` (`assigned` or `licensed`) and, if licensed, `uses` (`legal`).
A stand-in is an entry with `"placeholder": true` and a `"due"` date (yyyy-MM-dd): `doctor` and `status` count them, and
`doctor` fails once one is past due. Platform button glyphs are CC0 as drawings but remain the
platform holders' trademarks.

## 6. Credits and licence notices

Credits are generated from `assets.json`, never typed by hand, so they stay complete as assets change. Licence rules
here come from the licence texts themselves; not legal advice. Sources: `${CLAUDE_PLUGIN_ROOT}/docs/store-and-legal.md`.

```powershell
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 credits -Json -Quiet   # CREDITS.md, credits.json, THIRD-PARTY-NOTICES.txt in the project
```

```json
{ "assets": [
  { "path": "art/knight.png", "title": "Knight Sprite", "author": "Jane Doe",
    "source": "https://opengameart.org/content/knight", "licence": "CC-BY-4.0", "modified": "recoloured" },
  { "path": "addons/tween_kit/**", "title": "Tween Kit", "author": "Sam Roe", "copyright": "2021 Sam Roe",
    "source": "https://github.com/example/tween-kit", "licence": "MIT" },
  { "path": "fonts/sample_sans.ttf", "title": "Sample Sans", "author": "The Sample Sans Project Authors",
    "source": "https://example.org/sample-sans", "licence": "OFL-1.1", "licenceFile": "fonts/OFL.txt" },
  { "path": "art/player/**", "source": "own", "licence": "own" } ] }
```

| Licence | Shown to players | Shipped with the game |
|---|---|---|
| CC0, Unlicense, 0BSD | nothing (a thank-you is kind) | nothing |
| CC BY, CC BY-SA, OGA-BY | title, author, source and licence (TASL), and "modified" if changed; CC BY 3.0 and OGA-BY need the title | nothing more |
| MIT, ISC, BSD | nothing required | the copyright line and the licence text |
| Apache-2.0 | nothing required | the licence text, and the upstream NOTICE file's attributions |
| OFL-1.1 (fonts) | nothing required | the copyright line and the licence text |
| MPL-2.0 (gdext, Rust bindings) | nothing required | the licence text and where the source of those files is; your changes to them are MPL-2.0 too |
| CC BY-NC, GPL family | refused by `credits` | |

- A credit is not a notice: an MIT library needs its licence text shipped, even if it is also thanked on screen; a CC BY
  image needs a visible credit, not just a line in a file nobody opens.
- `credits` fails (`credits-invalid`, the files are still written) for a credit without an author or a URL source, an
  MIT/BSD/ISC/OFL/Apache entry without its `copyright` line or `licenceFile`, an MPL-2.0 entry whose `source` is not the
  URL of its source code, and non-commercial or copyleft licences; it warns for a CC BY 3.0 credit without a title, an
  Apache entry without its `noticeFile`, a modified MPL-2.0 entry and each file no entry covers (`asset-not-listed`).
- A hand-written file of one of the three names stops it (`credits-not-generated`): move its credits into `assets.json`,
  then rename it.
- It writes `CREDITS.md` (required credits, then thanks, then the engine); `credits.json`, sections with translation-key
  headings (`CREDITS_THIRD_PARTY`, `CREDITS_THANKS`, `CREDITS_ENGINE`) and one line per work, for the credits screen; and
  `THIRD-PARTY-NOTICES.txt`: every notice, plus **Godot's** MIT text and its third-party components with their licence
  texts (read from the engine: `Engine.GetLicenseText`, `GetCopyrightInfo`, `GetLicenseInfo`; FreeType's licence asks
  binary releases to say they are based in part on the FreeType Team's work), and for C# games the **.NET runtime's**
  notices, which a C# export does not ship by itself. `export` copies it next to the executable.
- The Godot logo in the default boot splash is itself CC-BY-4.0; the engine notices cover it.

The credits screen:

- Reachable from the main menu at any time, never locked behind finishing the game (IGDA Game Crediting Guide 10.1);
  scrolling credits can be paused (WCAG 2.2.2, `ui-accessibility`).
- The team first (by discipline, leads before teams, names as people want them), then third-party assets from
  `credits.json`, then "Made with Godot Engine", then a Licences screen showing `THIRD-PARTY-NOTICES.txt`.
- Headings translated, names never (`localization`).
- Load the file at run time with `FileAccess` (`res://credits.json` is a JSON file and ships as is).

## 7. Prove it

- [ ] `doctor` reports no asset without an entry and no pixel art import that blurs; `credits` passes with `unlisted` 0
- [ ] `bench` before and after an atlas (`drawCalls`), a compression change (`textureMemoryMB`) and LODs (`primitives`)
- [ ] `shot` at the game's resolutions, with pixel art crisp at integer scale (`look`)
- [ ] a new character or prop is in the game's lineup scene and the golden set still matches it (`look` section 2)
- [ ] a moved or renamed model still opens in every scene that uses it
- [ ] the credits screen opens from the main menu and shows every required credit
- [ ] `THIRD-PARTY-NOTICES.txt` is next to the executable in every export (and on the store's legal page if it has one)
