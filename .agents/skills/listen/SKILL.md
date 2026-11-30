---
name: listen
description: Use when the user is choosing how the game sounds, comparing two sound directions or a sound change with how it was before, or deciding the sound pillars, levels or families.
disable-model-invocation: true
---

# /listen: choose a sound direction by ear, on the game's own play

The audio counterpart of `/look`. The user makes the calls by ear; you give them the same play with each direction at the
same loudness, ask one question, and write the choice down where `audio` holds the game to it
(`docs/sound-checks.md` in the kit).

## 1. What sound is for (first run only)

`audio -Json` returns `audio.style`. If it has no pillars, ask the user, one multiple-choice question each, and write the
answers into `docs/STYLE.md`'s Sound section (template: `${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/STYLE.md`):

- what sound does here: information (hits, warnings, combos) or mood; where people play (phone speakers lose the bass, so
  what matters lives in the midrange); the budget (a composer, a library, generated sounds); whether music follows play;
- `- Pillars:` three or four words, and `- Is never:` what it never is (`dry, wooden, small` / `metallic, epic`);
- the source palette for effects (mouth sounds, foley, synths, one drum kit) and for music (instruments, tempo range,
  mode, era), and reference tracks with what to take from each, as for the art reference board.

## 2. The same play, recorded per direction

A recording cannot be re-scored like a screenshot: the play is recorded again with the other sounds. That gives the same
footage only when the bot's play is deterministic (`--fixed-fps` and a seeded bot; the `determinism` skill). Check it
first: record the run twice with the same sounds and compare.

```powershell
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 audio -Mix -Seconds 45 -GameArgs '--autoplay' -Results listen/a -Json -Quiet
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 audio -Mix -Seconds 45 -GameArgs '--autoplay' -Baseline listen/a -Results listen/a2 -Json -Quiet
```

`audio.mix.baseline.same` true means the same mix, window by window on Master (`p95DiffDb` at most 1 dB). If it is false,
the comparison would hear the bot, not the sounds: make the play deterministic first. `changedPercent` and `maxDiffDb`
say how much moved; between two directions a rare sound can change few windows and still matter.

Each direction is a folder laid out like the project with only its sound files (`listen/dir-b/sfx/hit.wav` replaces
`res://sfx/hit.wav`); `-SoundSet` plays the game from a copy with that folder laid over it. Put an empty `.gdignore` in
`listen/` first: otherwise Godot imports the directions into the game, exports ship them and `audio` checks them as the
game's own sounds.

```powershell
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 audio -Mix -Seconds 45 -GameArgs '--autoplay' -SoundSet listen/dir-b -Baseline listen/a -Results listen/b -Json -Quiet
```

`audio.mix.soundSet.replaced` lists what it changed (`added` is a file the game does not have, so nothing plays it).

## 3. Listen, at matched loudness

Give the user `audio.mix.matched` of each run (`mix-matched.wav`, -23 LUFS): the louder version wins every blind test
whatever its quality. Ask them to listen in this order: at a very low volume (what still sticks out is too loud, what
disappears is too quiet), on phone or laptop speakers, then on headphones. Say which file is which only after they answer
if they agree to listen blind.

Ask one question: keep A, take B, or a named change ("B, with the hits shorter"). Never average two directions.

## 4. Write it down

Log the choice under STYLE.md's Choices: `- <yyyy-mm-dd>, sound: <what was chosen and why, in one line>`. When it
settles a rule, offer it as a row:

- a kind's level or its place over another in the mix: **Sound levels** (`voice | -24 | | 2 | music 6`);
- a sound with takes and its golden take: **Sound families**;
- a cue's tempo: **Music cues**.

Then `audio -Json` holds every file to it. Once the plan's `beta.audiolock` is done its warnings fail the run, so from
there a change is a mix fix, not a new direction.
