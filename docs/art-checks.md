# Art consistency checks: design

**Status: proposed, not built.** This note settles how the art checks in issues #328 to #339 fit together, before any of
them is built (tracked in #340). Each issue has its own review comment; this page is what they share. The research behind
the art skills is in [art.md](art.md).

Drift in a game's look comes from several places at once: asset packs from different artists, art made by agents, each
level lit and graded on its own, UI made separately, mixed filtering or scale, and placeholders that ship. The checks below
meet each of these at a different stage (files, imports, screenshots, the plan), so they have to agree on what the rules
are, where they live and when they bite.

## 1. Where rules live: STYLE.md holds values, art.json holds scope

`docs/STYLE.md` (template `ci/godot/templates/STYLE.md`) is already read by tools: the `Resolutions:` line by `shot` and
`doctor`, the Palette table by `shot`'s palette check (`Read-StylePalette`, `ci/godot/lib/Palette.ps1`). The new checks add
`art.json` next to `project.godot`. To keep one decision in one place:

| Goes in STYLE.md (what the user decides, in words they read) | Goes in art.json (where to look and how strictly) |
|---|---|
| Palette, with roles and ramps | The asset classes and their globs |
| Type table: role, font file, size, line spacing (#334) | Tolerances (the palette's CIEDE2000 tolerance, a default of 3 as `shot`) |
| Value, saturation and light rules, in prose | Exceptions: files, nodes or scenes a rule skips |
| Grading ranges: exposure, glow, fog, adjustments (#330) | Which checks are on, and `strict` (section 5) |
| Choices: every decision, dated (#328) | The lineup scene and the reference object (#337, #339) |

So when `/look` promotes a Choice into a rule (#328), the value goes into STYLE.md (a palette row, a range) and only its
scope, if it needs one, into `art.json`. The user reviews one document; tools read both.

Grading ranges are the only new table in STYLE.md besides Type, one row per setting:

| Setting | Range | Why |
|---|---|---|
| tonemap_exposure | 0.9 to 1.1 | one exposure across levels |

## 2. One list of asset classes

Four checks each need a group of files: import rules (#331), pixel-art rules (#335), the lineup (#337) and budgets (#339).
They share one list, so a new enemy folder is added in one place:

```json
{
  "style": "pixel",
  "strict": false,
  "classes": {
    "characters": { "glob": "art/characters/**", "lineup": true, "grid": 16,
                    "import": { "mipmaps": false, "compress": "lossless", "maxSize": 512 } },
    "ui":         { "glob": "ui/**", "palette": true },
    "props3d":    { "glob": "models/props/**", "texelDensity": [256, 512], "maxTriangles": 4000 }
  },
  "lineup": "res://style/lineup.tscn",
  "reference": { "scene": "res://props/door.tscn", "height": 2.1 },
  "exceptions": { "wholeScale": ["res://levels/parallax/**"] }
}
```

- A class is a glob plus the rules that apply to it. A rule a class does not name is off for it.
- `"style": "pixel"` fills in the defaults `doctor` already checks for pixel art (`Get-PixelArtImportReport`,
  `ci/godot/lib/Assets.ps1`): no mipmaps, no lossy or VRAM compression, integer stretch. `doctor` keeps its own check for games
  without `art.json`; both call the same function.
- In Godot 4 texture filtering is not an import setting: it comes from `project.godot` and each node's `texture_filter`, so
  a class's `filter` rule is checked in scenes, not in `.import` files (#331).

## 3. Where two issues must agree

**The Choices line (#328 and #336).** `/look`'s decide mode writes the style pick as

    - 2026-12-01, style target: direction B (warm rim light, flat shading); A was too busy at 1280x800.

and the vertical-slice gate's new `style` check passes when the Palette table has colours and Choices has a line with
`style target:`. Any other dated Choice (a critique during the prototype) does not pass it.

**Lightness (#333 and #338).** The greyscale view and the per-screen histograms both use CIE L*. They compute it once, in C#
from the saved PNG, with `ColorMath` in `ci/godot/tools/Palette.cs`, which the palette check already uses. `shot.gd`'s
colour-vision simulation stays in GDScript; greyscale (`achroma`, a fourth `-ColorVision` kind) is the one kind made on the
PowerShell side, so the two numbers can never disagree.

**Files and screenshots (#329 and `shot`).** The `art` runner's colour inventory maps each colour to the files that set it.
When `shot` reports an off-palette colour, the finding names where that colour is set, which a screenshot alone cannot.

## 4. Gaps the issues leave, closed here

- **Colours in code.** The `art` runner reads `.tscn` and `.tres` only; `Color("#ff00ff")` or `modulate = Color(…)` in a
  script bypasses it. Once #332 writes a `Palette` class, an `architecture` rule warns about colour literals in `.gd` and
  `.cs` outside it.
- **When findings bite.** Every art finding starts as a warning: in production, art changes daily. The art lock gate (#336,
  in the alpha-beta phase) is when they become failures: `/look` sets `"strict": true` in `art.json` when the gate passes,
  as placeholders already turn from warnings into failures past their due date.
- **Who acts on them.** `status` suggests commands from `ci/godot/workflow.json`. A rule there, "art findings in the last
  test run: run `/look`", sends them to the skill that can fix them, instead of leaving them in `test` output.

## 5. Practical limits

- **Skill size.** `asset-pipeline` is at 13,954 of the 16,384 bytes `Test-Skills` allows, so the golden set and lineup
  recipe (#337) goes into `look` (5,649 bytes), which also owns approving a new lineup; `asset-pipeline` gets a pointer.
- **Speed.** The `art` runner runs with every `test`. Reading scenes is fast; decoding hundreds of PNGs (#335) is not
  free. Results are cached per file (path, size, modification time) under `.godot/`, so an unchanged sprite is not decoded
  twice, and the cost is measured on a benchmark game before the runner is on by default.
- **Switching it on.** Like `juice`, `layout` and `textsize`, the `art` runner runs when `art.json` exists. `/look` writes a
  starter `art.json` (no classes, palette and fonts on) when it writes STYLE.md, and `doctor` says once when STYLE.md has a
  palette but there is no `art.json`.
- **Add-ons and tests.** Every scan skips `addons/` and `tests/`, as the `architecture` runner does: GUT ships its own Themes,
  full of colours that are not the game's.

## 6. Order

0. This note, agreed.
1. The Type table in the template (#334, part one); `/look`'s decide mode (#328); the two plan gates and the `style` check
   (#336); the greyscale view (#333, step one).
2. The `art` runner: Theme and UI colours (#329), fonts (#334, part two), the colour inventory, the lineup check (#337),
   `strict`.
3. Import rules (#331) and source PNG checks (#335) on the class list, with `Palette.cs` reading alpha and `tRNS`, and the
   cache.
4. Environment and grading (#330); palette files and the colour-in-code rule (#332); histograms (#338); 3D density, scale and
   budgets from imported meshes (#339).
