# {{GAME}}: style guide

<!-- Written once with the user by /look, then the reference for every screenshot critique. The "Resolutions:" line is read
     by tools: keep it on one line, comma-separated, the design resolution first. The Palette table is read by `shot`: every
     #RRGGBB in its rows is a palette colour (put a ramp's shades in one cell, space-separated, each after its name:
     "Dark #1A1410 Mid #6E5A4A"), and each screenshot reports the share of its pixels in colours off the palette. The Group
     column sorts colours by where they are used: UI applies to every screen, any other group to the scenes art.json maps
     to it (docs/art-checks.md in the kit). The Grading, Type, Shapes and Icons tables are read by tools too. -->

Resolutions: 1920x1080, 1280x720, 3840x2160

## Palette

| Group | Role | Colour | On Background | Use |
|---|---|---|---|---|
| UI | Background | #1E1E24 | | |
| UI | Text | #F2F2F2 | 14.8:1 | |
| UI | Accent | #FF8A5B | 7.1:1 | the one thing to look at |
| UI | Danger | #F2555A | 4.9:1 | damage, warnings |

A level or area with its own look gets its own group: a `ramp` row with its shades named, darkest first, and the colours
only it uses (`| World area 1 | ramp | Dark #1A1410 Shadow #3B2E26 Mid #6E5A4A Light #B39A80 Highlight #EFE2CF | | stone |`).

Every colour the game draws with is in this table; anti-aliased edges and translucent blends of two of them are fine.
`shot` reports each screenshot's share of other colours (`shots[].palette`), and fails over a limit with
`-MaxOffPalettePercent`.

Every text colour is at least 4.5:1 on the backgrounds it is used on (WCAG 1.4.3). Work the ratio out with WCAG's
formula (`ui-accessibility`); do not judge it by eye.

## Grading

The values the look's settings may take, by group: the Environment, the lights, full-screen shaders. Setting is
`<Godot class>.<property>` or `Shader:<shader file>.<uniform>`; Allowed is `a to b`, `one of x, y`, `on` or `off`, a
`#RRGGBB`, or `group <name>` (a colour of that palette group). Leave it empty until a level's look is decided.

| Group | Setting | Allowed | Why |
|---|---|---|---|

## Type

| Role | Font | Weight | Size at 1080p | Line spacing | Use |
|---|---|---|---|---|---|
| Title | | | | | |
| Body | | | | | |
| Button | | | | | |
| HUD numbers | | | | | |
| Caption | | | | | |

The Font column names the font's file (`res://fonts/Inter-Bold.ttf`); a `FontVariation` counts as the font it is based on.
One row per text role (title, heading, body or dialogue, label or button, HUD numbers, caption or subtitle): font, weight,
size at 1080p, line spacing (120-145% of the size) and, for body text, the line length (45-90 characters). At most two
families, each with a role; HUD numbers in equal-width (tabular) figures; capitals only under one line, with 5-12%
letter-spacing (`typography`). Marks in the text: curly quotes, `…`, `–` and `—`, never `...` or `--`. A sans-serif option. Smallest text at 1080p, measured as body height (ascender to
descender): 18 px on PC, 26 px on console and TV (XAG 101); a UI scale setting up to 200%. HUD numbers 32 px or more.

## Shapes

One shape language for every box the UI draws. Style is the Control class and style name as the theme names them
(`Button/normal`, `PanelContainer/panel`, `TooltipPanel/panel`), a class for all its styles and its subclasses' (`Button`), `*/<name>`, or `*`
for all; the most specific row applies. Box is `StyleBoxFlat`, `StyleBoxTexture` (a nine-patch) or `StyleBoxEmpty`; Corner
radius, Border and Shadow are pixels (`2`, or `0 to 4`); Anti-aliasing is on or off (Godot draws it only on rounded or skewed
boxes); Textures are the files a `StyleBoxTexture` may use (globs). An empty cell is not judged. Godot's default theme rounds
most boxes no Theme styles (radius 3 for buttons, panels, line edits, lists and popups, more for sliders, progress and
scroll bars, anti-aliasing on), so a `*` row holds those too.
A pixel game: `| * | StyleBoxFlat | 0 | 0 to 2 | 0 | off | | pixel-ruled boxes |`.

| Style | Box | Corner radius | Border | Shadow | Anti-aliasing | Textures | Why |
|---|---|---|---|---|---|---|---|

## Icons

One meaning per icon and one icon per meaning. Icon lists the meaning's files: an image, an `AtlasTexture` `.tres`, or a sheet
and its region, `res://ui/icons.png [16, 0, 16, 16]` (x, y, width, height). A meaning's variants (full and empty, 16 and 32
px) go in its one row. `art.json` marks the icon folder (`"icons": true` on its class); portraits and backgrounds are not
icons.

| Meaning | Icon | Use |
|---|---|---|

## Readability

- Text contrast at least 4.5:1 against what is behind it, after the post-process grade; 3:1 only for large text (36 px on PC, 52 px on console, at 1080p: XAG 102),
  and for focus rings, slider tracks, checkboxes and HUD icons (WCAG 1.4.3, 1.4.11).
- Nothing is told by colour alone: states and teams also get an icon, shape or word (1.4.1).
- Everything important inside the central 90% of the screen (safe area).
- No text or button overlaps another at any listed resolution, or at 200% UI scale (1.4.4).
- Clickable controls at least 24 x 24 px at 1080p; the focused control always has a visible outline (2.5.8, 2.4.7).

## Reading the game world

From Team Fortress 2 and Valve's other games (`docs/valve.md`): the player must tell who and what at a glance.

- Read order: side or team by colour, role by silhouette and proportions, the held item by the strongest contrast
  (TF2 puts it at chest level). Every character and enemy is recognisable as a flat black shape.
- The world is less saturated than the characters and the things to interact with; shadows go cool rather than black,
  and edges are picked out with rim light rather than outlines.
- One look per gameplay property, everywhere: whatever breaks, climbs, burns or opens looks the same in every level.
- Light leads: the way on and the object that matters are the warmest or brightest spot in the frame.
- Cosmetics and skins change colour and texture inside the item's shape, never the shape.

## Motion

- Feedback starts within 100 ms of the action (juice.json checks it).
- UI transitions 150 to 250 ms, ease out; nothing bounces more than once.
- Screen shake and flashes can be reduced in the settings; never more than three flashes a second over about 20% of the screen
  (WCAG 2.3.1, XAG 118).

## Sound

- The sound palette's rules and limits, one line each, from what the game wants the player to feel (Hidden Folks uses
  only mouth sounds; Among the Sleep makes a dragged chair sound huge so the player feels small).
- Any half second of audio, like any screenshot, is recognisably this game.
- Pillars: <three or four words the sound always is, e.g. dry, wooden, small>
- Is never: <what it never is, e.g. metallic, epic>
- Loudness targets and checks: `game-audio`; the tables below are what `audio` holds the files to
  (docs/sound-checks.md in the kit).

## Sound levels

<!-- Each kind's house level: Level in LUFS for files of 1 s or more, Short in dBFS of the loudest 50 ms for shorter
ones, Tolerance in dB, and Over: the kinds it sits over in the mix where both play (audio -Mix). -->

| Kind | Level | Short | Tolerance | Over |
|---|---|---|---|---|
| voice | -24 | | 2 | music 6, ambience 6 |
| ui | | -20 | 3 | ambience 0 |

## Sound families

<!-- A sound with several takes: Files (globs), its Golden take (finished and mastered; the others are held to it), at
least Takes files, and the most a randomizer may vary Pitch (x) and Volume (dB). -->

| Family | Files | Golden | Takes | Pitch | Volume |
|---|---|---|---|---|---|

## Music cues

<!-- Cues used by an AudioStreamInteractive or synced to the beat: the tempo their Ogg import must carry. -->

| Cue | BPM | Beats | Bar | Key |
|---|---|---|---|---|

## Choices

Writing: once the tutorial is over, no text that lectures the player ("Tap a letter below"), and no text that spells out
what an icon already says ("+8 HP +1 ATK" beside the heart and the sword).

Decisions made with /look, newest first, so later critiques respect them:

- yyyy-mm-dd, screen: what was chosen and why.
