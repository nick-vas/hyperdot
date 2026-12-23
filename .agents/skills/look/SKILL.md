---
name: look
description: Use when the user asks how the game looks, is choosing a visual style, wants its screens critiqued, is choosing between a visual change and how it was before, or wants options for one asset.
disable-model-invocation: true
---

# /look: style guide, screenshot critique, before and after

Screens are judged against a written style guide, at the resolutions the game targets, from real screenshots. The user makes
the visual calls; you show them evidence and record their choices.

**Options for one asset** (a floor, a wall, a prop, a material: "make it rougher, give me options"): read
[options.md](options.md) and follow it step by step. It starts from the textures the project already has and the area's
palette ramp, and no option reaches the user before the checks and the verifier pass it.

## 1. The style guide (first run only)

`status -Json` returns `look.styleGuide`. If it is null, write `docs/STYLE.md` from `${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/STYLE.md`
with the user, one multiple-choice question per section: target resolutions (design resolution first), palette (offer the
colours the game already uses: `test -Runners art -Json` lists them in `runnerResults[].inventory`, with where each is set), type (the roles and the one font, size and line spacing of
each, from `typography`) and smallest text size, readability rules, motion rules.
Keep the `Resolutions:` line on one line; tools read it. Tools read the Palette, Type and Grading tables too, in the
template's shapes: a level or area with its own look gets its own palette group (a `ramp` row with its shades named,
darkest first), and Grading stays empty until a level's look is decided. Write `art.json` next to `project.godot` as `{}`
if there is none; its `"groups"` maps scenes to palette groups (`{ "groups": { "levels/cave/**": "World cave" } }`), so
`shot` checks each screen against its own group and UI.

Before art agents start, gather real reference (photos or video of the places and objects, in `docs/reference/`) and
link it from STYLE.md: before OutRun, Yu Suzuki and Yoji Ishii took a road trip across a continent with a video
camera. The user's rough sketches or photos are source material: agents clean, colour and add effects, keeping the
original beside the result (Hitoshi Yoneda draws by hand, scans, then adds effects; *Untold History*).

## 2. Choosing the style (decide mode)

Before the vertical slice is built out, the style is picked once, then copied into every asset. Start from what the team
can produce at the volume the scope needs, not from one hero image. Write three adjectives for the style and a "never"
list, and gather reference that says what to take from each picture ("this rim light", not "this vibe").

Build one style-target scene at the gameplay camera: the player, one enemy, a pickup, a tile set, a background and the
HUD. Make two or three directions of that same scene, as separate scenes (`res://style/target_a.tscn`, `_b`) or as one
scene with a flag the game reads (`-GameArgs '--style=b'`), and shoot each at the design resolution:

```powershell
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 shot -Json -Quiet -Scene res://style/target_a.tscn,res://style/target_b.tscn -Resolution 1920x1080 -Output screenshots/style
```

Add `-ColorVision achroma` to compare the directions in greyscale too: a direction whose characters only stand out by hue
in colour sinks into the background there. Judge them at real size and in motion, never zoomed in. Ask one multiple-choice question with each picture's path: which
direction, or one named change to one of them. Log the pick under Choices exactly as

    - 2026-12-01, style target: direction B (warm rim light, flat shading); A was too busy at 1280x800.

with today's date: the plan's `slice.style` gate reads that line. Then write the pick's rules into STYLE.md: its colours
into the Palette table, its boxes into Shapes (corner radius, border, shadow, anti-aliasing, or a nine-patch's textures;
Godot's default theme rounds most boxes no Theme styles), each icon's one meaning into Icons, any lighting or grade
values into Grading (the `lighting` skill names the sun, GI and sky rows; `shot` then compares the values that win in each
picture with it: `look.problems`, a value outside its row or one that differs inside an area). A later Choice that applies to the whole game (one font
for numbers, one exposure) is promoted the same way: its value into a STYLE.md table, its scope into `art.json`. Keep one
finished example of each kind of asset in `docs/style/golden/` and compare new work with it, not with memory. The style is
locked at the end of the vertical slice; at the `beta.artlock` gate the content is, and after it art changes are fixes: the
`art` runner's warnings then fail the tests.

The game keeps a lineup scene (`res://style/lineup.tscn`, named by `art.json`'s `"lineup"`): every character and prop side
by side at gameplay scale, under the gameplay camera, on a neutral background, labels off; a level's background is one more
scene or a `-GameArgs` flag. Mark those folders in `art.json` (`"classes": { "characters": { "glob": "art/characters/**",
"lineup": true } }`) and the `art` runner names each one missing from it. Approve it like any change (section 4), with
`shot -Scene res://style/lineup.tscn -Baseline docs/style/lineup`, and keep the approved pictures in `docs/style/lineup`.

When `status` suggests `/look` (the art runner warned), read `runnerResults[].warnings` of the art runner and, for each, ask
whether to fix the file or promote the choice into STYLE.md (a palette, Type, Shapes or Icons row) or an `art.json` exception.

## 3. Critique

Hand the screenshots to the `godot-verifier` subagent so the images stay out of this conversation: every screen the user named
(or the main scenes from `status` `inventory.scenes`), at every resolution in `look.resolutions`:

```powershell
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 shot -Json -Quiet -Scene res://ui/Menu.tscn,res://ui/Hud.tscn -HideGroup none -Resolution 1920x1080 -RequireResolution -Output screenshots/1920x1080
```

A state reached only by playing (an open panel, a multiball, a level launched from a gym) is pictured with `shot -Flow <file>` instead of
`-Scene`: a flow with a `{ "shot": "<name>" }` step where the picture is wanted (`ui-flows`). Do not leave such a state unseen.

`-RequireResolution` makes a picture of another size fail with `shot-size`. A project whose stretch aspect is `keep` (Godot's default) renders its base
size with bars in any window, so `-Resolution 2560x1080` would otherwise hand back a 1920x1080 picture that looks like a wide layout and is not one
(six rounds once passed without judging 21:9 and 4:3 for that reason; `doctor` warns about it too). When a resolution fails with `shot-size`, that
layout is not shown: do not judge a picture as if it were that size. Report it as a finding (resolution | not shown | the stretch mode and aspect from
the error), run the other resolutions, and let the user choose between aspect `expand` (or `keep_width`, `keep_height`) in Project Settings > Display >
Window > Stretch and dropping the resolution from the `Resolutions:` line of `docs/STYLE.md`.

Ask it to judge each picture against `docs/STYLE.md` and its "Choices": text too small or clipped, contrast, overlap, things
outside the safe area, colours off the palette (`shots[].palette`: `offPalettePercent`, `colours[]` and the marked
`palette.image`; a `palette.problem` means the style guide has no palette table yet), screens that disagree with each other, and the rules in
`ui-accessibility` that a picture can show (colour alone, focus outline, target size, text painted into images).
Name the WCAG criterion with each accessibility problem. Ask it for type problems too, by the rules of `typography`: more
than two families or two fonts in one line, a paragraph in capitals, body lines far outside 45-90 characters, HUD numbers
that change width, straight quotes, `...` or `--` where `’`, `…` and `—` belong, and a text role that differs between
screens. Take the design resolution again with
`-ColorVision protan,deutan,tritan,achroma` and ask it to compare each `shots[].colorVision` picture with the original: team colours,
health bars, map markers, selected or locked states and must-not-confuse pairs that become the same colour there, and
markers that sink into the background (1.4.1). With palette groups, `values.groups[].furthest` names the screen whose
value or chroma strays most from the rest of its area: ask the verifier whether that is the area's intent or drift. Put the
player, enemies and pickups in the node group `hyperdot_foreground` and `shots[].foreground` measures them against what
surrounds them (under 10 L* apart is a warning). The `achroma` picture is also the value view: the player, enemies and
pickups must still read against the background there, by lightness alone. For each gameplay screen, also ask it to name the first, second and
third read (what the eye finds first, next, last; Zach Gage, GDC): flag state the player needs all the time (status
effects, the current goal) drawn smaller than decoration, and screens where the second and third reads are the same size.
Report the problems as a table:
screen | resolution | problem | rule it breaks | screenshot path. Do not fix anything the user has not chosen to fix.

## 4. Before and after

For a visual change, take the "before" pictures first, at the design resolution:

```powershell
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 shot -Json -Quiet -Scene res://ui/Hud.tscn -HideGroup none -Resolution 1920x1080 -Output screenshots/before
```

Make the change, then compare:

```powershell
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 shot -Json -Quiet -Scene res://ui/Hud.tscn -HideGroup none -Resolution 1920x1080 -Output screenshots/after -Baseline screenshots/before
```

Each shot gets `compare.changedPercent` (at quarter size), `compare.bands` (pixels by how far they moved, at full size) and
`compare.image`: before | after | changes in red. Look at the comparison image,
then ask one multiple-choice question: **Keep before**, **Take after**, or one or two **named tweaks** you can see would help.
Put the comparison image's path and a one-line description of what changed in the question, so the user can open it. A comparison
with empty `bands` means the edit did not reach that screen; say so instead of asking. For regression checks,
`shot-tolerances.json` in the baseline folder sets each picture's allowance with a reason (docs/shot-tolerances.md);
`shot-no-baseline` means no picture had a baseline there: make them with `-Output <that folder>` and no `-Baseline`.

Revert or keep the change as chosen, and add the decision under "Choices" in `docs/STYLE.md`
(`yyyy-mm-dd, screen: what was chosen and why`), so later critiques respect it.

## 5. Feel

How the game feels in motion is `game-juice`: offer it when the critique is about responsiveness rather than layout.

## 6. Levels: composition and set dressing

What a level's pictures can be checked for, and how. Take each level's main views with `shot` and hand them to the
verifier as in section 3.

- **The path reads first.** The way on (the road, the lit door, the ledge to climb) is the brightest or most contrasting
  thing in the view, and lines in the set (rails, roof edges, the road's curve, `world` §5) lead to it. Ask the verifier
  for the first read of each level view; a decoration that wins it is a finding.
- **Value hierarchy, in greyscale**: `-ColorVision achroma` and `values` (section 3). Near is darker or more contrasting
  than far, and the play space sits in its own band.
- **A palette per area**: a Group per area in the Palette table of `docs/STYLE.md` and `art.json` `"groups"` mapping each
  level's scenes to it (`docs/art-checks.md`). `shot` then checks each level against its area's palette and the `art`
  runner names the files that stray, so the forest and the mine never share a palette by accident.
- **Silhouettes**: put what the player acts on (pickups, doors, enemies, levers) in the `hyperdot_foreground` group.
  `shot` draws each one in a flat colour on black (`shots[].silhouettes.image`) and gives each member's `pixels`,
  `percent` and `box`, with `touching`: the other members whose silhouettes meet its own. It warns about a member that
  shows nothing of itself (covered or off screen), one under `minPercent` (0.03% of the picture, a 25 x 25 px patch at
  1920 x 1080, too small to read as a shape) and two that touch, which read as one shape. Ask the verifier whether each
  silhouette still says what it is.
- **Scale**: a door, a stair and the player capsule in every level, which the `art` runner's scale rule checks (section 2's
  lineup for characters).
- **Clutter in bands**: props dense at the edges and sparse in the walking path; nothing the player can snag on placed
  on a route (`placement_check.gd` checks where levels place things).
- **Environmental storytelling**: each space answers "what happened here" with a few placed details (a toppled chair, a
  trail of footprints, an unfinished meal). Ask the verifier to name the story it reads in each view; no answer is a
  finding, a wrong one is worth a question to the user.
