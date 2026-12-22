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

List the project's textures and materials of that kind before making anything. `test -Runners art` writes
`test-results/art/art-textures.json`: the images (asset packs under `addons/` included) and the materials written as text,
with their size, median luminance (`luma`, 0-255) and mean colour, the nearest palette colour and its groups, the materials
using each image, and its `assets.json` licence. Pick by name and folder (stone, cobble, slab, moss, floor), then prefer
those whose `nearest.groups` holds the area's group or whose `luma` is near the ramp's. `pending: true` is measured by
the next run. `unread[]` names binary resources, models and pack scenes whose materials it does not list: check those by name too.
Without a shell, search the files by name (`*.png`, `*.jpg`, `*.webp`, `*.tres`, `*.material`). Build the options from
what fits: retint to the ramp, rescale, blend two, overlay a detail texture, or add decals. Shades come from the group's
ramp, never from a guess.

- Something of that kind exists: a new or generated texture (noise, code, a new image) needs the user's yes first, with the
  reason each existing one does not fit.
- Nothing of that kind exists: say so in the reply, then make one.

## 3. Reference

One line per option on what it takes and from where: a picture in `docs/reference/`, or the user's own words. An option
with no reference is a guess; say which.

## 4. Framing

Two views per option, at the design resolution and the same size for every option (`-RequireResolution`): the gameplay
camera, and a close view where the subject fills most of the frame. No overlay, title card or HUD over the subject: `shot`
hides the `hud` group before each picture (`-HideGroup hud,<your overlay group>`), `-Wait <seconds>` passes a title card
that fades on a timer, and a game flag can start the scene past it. A subject that is a thin strip of the picture cannot be judged.
Make each option reachable by one flag the game reads (`--floor=b`) or as its own scene, and the close view by a second
flag that moves the camera (`-GameArgs '--view=close'`). Put the asset's node in the `hyperdot_subject` group: `shot`
measures only what that group draws.

## 5. Checks

One run per view shoots the current look and every option and checks them all (here the close view; for the gameplay
view, where the asset may be a small part of the frame, add `-MinSubjectPercent 1`):

```powershell
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 shot -Json -Quiet -Scene res://levels/cave.tscn -Options floor=current,a,b,c -GameArgs '--view=close' -Resolution 1920x1080 -RequireResolution -Output screenshots/options/close
```

(`-Options scenes -Scene res://style/floor_a.tscn,res://style/floor_b.tscn` for one scene per option.) Read the JSON
before any picture. `ok: false` means an option failed; `options.rows[]` says which and why:

- `shot-off-palette`: over 5% of the whole picture, not only the subject, off the `docs/STYLE.md` palette.
- `shot-options-out-of-range`: the subject's median L* is outside its group's ramp, plus or minus 10 (`options.ramps[]`).
- `shot-options-alike`: under 3% of the subject differs from another option's; the two are one option, or the game never
  read the flag. `-Expect monitor:<name>=option` tells which: a Performance monitor the game registers that reads the
  option applied by its place in the list (0 for `current`), or
  `shot-expect-unmet`.
- `shot-subject-small` or `shot-subject-missing`: the subject is under 5% of the frame, or nothing is in `hyperdot_subject`.
- Gameplay still reads: with `hyperdot_foreground` set, `shots[].foreground` must not warn `readsByHueAlone`; add
  `-ColorVision achroma` to see it by lightness alone.

Fix or drop each failing option and run again. Only a run where every option passes writes the sheet,
`options.sheet` (all options side by side, labelled). With fewer than two options left to pass, report what failed, with
the numbers, and the next step.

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
