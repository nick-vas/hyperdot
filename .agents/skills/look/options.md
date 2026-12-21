# Options for one asset

For "give me options for this floor / wall / prop / material": a few versions of one thing, shown together, the user picks.
Run the steps in order. The user sees options only after step 6 says SHOW; the Stop hook blocks a reply that presents
pictures the verifier failed.

## 1. Traits

Turn the user's words into 3 to 5 traits a picture can show: "rough cut, mouldy" becomes "uneven stone edges", "visible
joints", "green-grey growth in the joints", "reads as the same area as the walls". Add the area's palette group: `art.json`
`"groups"` maps the scene to it, and `docs/STYLE.md` gives its `ramp` shades. No group means the shades come from the
Palette table; say so.

## 2. What exists first

List the project's textures and materials of that kind before making anything. Search the project's files
(`*.png`, `*.jpg`, `*.webp`, `*.tres`, `*.material`) by name and folder: stone, cobble, slab, moss, floor; asset packs
often sit under `assets/` or `addons/`. (The art runner's `inventory` lists colours, not textures: an empty answer
there does not mean nothing exists.) Build the options from them: retint to
the ramp, rescale, blend two, overlay a detail texture, or add decals. Shades come from the group's ramp, never from a guess.

- Something of that kind exists: a new or generated texture (noise, code, a new image) needs the user's yes first, with the
  reason each existing one does not fit.
- Nothing of that kind exists: say so in the reply, then make one.

## 3. Reference

One line per option on what it takes and from where: a picture in `docs/reference/`, or the user's own words. An option
with no reference is a guess; say which.

## 4. Framing

Two views per option, at the design resolution and the same size for every option (`-RequireResolution`): the gameplay
camera, and a close view where the subject fills most of the frame. No overlay, title card or HUD over the subject: start
the scene past it with a game flag, or hide it for the shot. A subject that is a thin strip of the picture cannot be judged.
Make each option reachable by a flag the game reads (`-GameArgs '--floor=b'`) or as its own scene, and the close view by
a second flag that moves the camera (`-GameArgs '--floor=b,--view=close'`; several flags go in one comma-joined argument).

## 5. Checks

Shoot the current look first, then each option:

```powershell
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 shot -Json -Quiet -Scene res://levels/cave.tscn -GameArgs '--floor=current' -Resolution 1920x1080 -RequireResolution -Output screenshots/options/current
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 shot -Json -Quiet -Scene res://levels/cave.tscn -GameArgs '--floor=a' -Resolution 1920x1080 -RequireResolution -Output screenshots/options/a -Baseline screenshots/options/current -MaxOffPalettePercent 5
```

Read each run's JSON before any picture: `ok: false` (a crash, `shot-size`, `shot-off-palette`) means that option failed.

- **Off palette**: `-MaxOffPalettePercent 5` fails with `shot-off-palette`.
- **Too dark or too light**: in the close view the subject is most of the picture, so `values.lightness.median` (CIE
  L*) is the subject's. It must lie within the L* of the ramp's darkest and lightest shades, plus or minus 10. Work out
  each shade's L* once (sRGB to CIELAB, D65; `#5C5957` is about 38) and write it beside the ramp in `docs/STYLE.md`.
- **Alike**: `compare.changedPercent` under 3 against the current look or against another option (shoot one with
  `-Baseline` set to the other's folder) means the two are one option.
- **Gameplay still reads**: with `hyperdot_foreground` set, `shots[].foreground` must not warn `readsByHueAlone`; add
  `-ColorVision achroma` to see it by lightness alone.

Fix or drop each failing option. Fewer than two passing options means no sheet: report what failed, with the numbers, and
the next step.

## 6. The verifier's verdict

Hand the passing options' pictures to `godot-verifier` in options mode, with the traits. It answers per option and per
trait, yes or no with what it sees, says whether gameplay objects still read, and ends with SHOW or DO NOT SHOW. DO NOT SHOW
means fix and go back to step 5, or report. Never send its pictures with a question, and never show them unless the user
asks; then the reply's first line is the verdict.

## 7. Ask

One multiple-choice question: each option's sheet or picture path, and its trait results in one line. Record the pick under
"Choices" in `docs/STYLE.md` (section 4 of the skill), with the source textures the option used.

## Rationalizations

| Thought | Reality |
|---------|---------|
| "The user can judge it faster" | The user is the last check, not the first. Showing near-black options made the user do the kit's work and lose trust in it. |
| "Generated is quicker than finding the asset" | Listing the existing textures took under a minute; one round of generated options took fifteen and failed. |
| "It's a first try" | A first try still passes step 5, or it is reported as failed, not offered. |
| "The verifier is probably wrong" | Then check its numbers in the JSON and say so with them. A DO NOT SHOW stands until a new run passes. |
| "The user asked to see it" | Show it, with the verdict as the reply's first line. |
