# Sound checks

How `audio` checks a game's sound against the game's own rules (#357; the plan behind it is #359). The technical checks
(loudness, true peak, onset, hygiene, where each sound is used, each bus in the mix) are in [audio.md](audio.md); the fields
in [json.md](json.md). This page is the style layer: what a person decides, where it is written, and how strictly the kit
holds the files to it.

## 1. Where rules live

As for art ([art-checks.md](art-checks.md)): what a person decides lives in `docs/STYLE.md`, where to look and how strictly
in `sound.json` next to `project.godot`. Nothing is required: without either, `audio` runs its own checks with the kit's
defaults.

## 2. STYLE.md

The `## Sound` section's lines `- Pillars: dry, wooden, small` and `- Is never: metallic, epic` are read and reported
(`audio.style.pillars`, `never`), for a person or agent choosing sounds by ear (`/listen` reads them);
they are not checked. Lines still holding the template's `<...>` placeholder are skipped. Three tables are:

**Sound levels**: one row per kind of sound (music, voice, ambience, ui, sfx).

| Column | Meaning |
|---|---|
| Kind | the kind, as `audio` names it from the folder, the file name or sound.json `categories` |
| Level | the house level in LUFS of the kind's files of 1 s or more |
| Short | the house level in dBFS of the loudest 50 ms, for files under 1 s (integrated loudness needs 400 ms blocks) |
| Tolerance | dB either way (3 when empty); a file further off is a `house-level` warning |
| Over | the kinds it sits over in the mix where both play, "music 6, ambience 6"; replaces the kit's default order in `audio -Mix` (`mix-order`) |

**Sound families**: one row per sound with several takes.

| Column | Meaning |
|---|---|
| Family | its name |
| Files | globs, comma-separated (`sfx/steps/step*.wav`) |
| Golden | the finished, mastered take the others are held to: level within `familySpreadDb`, spectral centroid within 1.3 times, tail not over twice its own and 250 ms longer (`family-golden`) |
| Takes | at least this many files (`family-takes`), and at least this many streams in a randomizer of the family (`randomizer-few`) |
| Pitch, Volume | the most a randomizer of the family may vary them, x and dB (`randomizer-spread`) |

The takes' levels stay within `familySpreadDb` (1.5 dB) of their median (`family-spread`); in a declared family this
replaces the kit's own `take-level` and `tone` checks (`family-golden` judges brightness against the golden take).

**Music cues**: one row per cue that a NextBeat or NextBar transition or beat-synced gameplay needs.

| Column | Meaning |
|---|---|
| Cue | the file |
| BPM, Beats, Bar | what its import must carry (`bpm`, `beat_count`, `bar_beats`); a mismatch or a WAV is `music-cue` |
| Key | reported, not checked (key detection needs a tool such as aubio, left for later) |

## 3. sound.json

```json
{
  "categories": { "sfx/ui_*.wav": "ui" },
  "kinds": { "ui": { "sampleRate": 48000, "channels": 1, "maxSeconds": 0.3 } },
  "familySpreadDb": 1.5,
  "checks": { "cut-end": false },
  "exceptions": { "dc-offset": ["sfx/legacy/**"] },
  "strict": false
}
```

- `categories`: globs to kinds, first match wins, before the folder and name guess.
- `kinds`: per kind, `sampleRate`, `channels` and `maxSeconds` (`format`). UI under about 300 ms is the plan's figure.
- `checks`: a rule set to `false` is not reported. `exceptions`: files a rule leaves alone. A rule name `audio` does not
  report is a problem, so a typo does not silently do nothing.
- `strict`: the warnings fail the run, for a game without a plan.

Paths may start with `res://` or not. `doctor` and `audio` report what they cannot read.

## 4. The audio lock

`plan.json`'s `beta.audiolock` gate (manual, next to `beta.artlock`): once it is done, the warnings `audio` still reports
fail the run with `audio-style`, and so do STYLE.md cells and sound.json keys it cannot read (each turns its check off,
so leaving it would lock nothing). `mix-menu` and `mix-scene` (which scene the mix was recorded in) and `mix-short` (the game quit before `-Seconds` was over) stay warnings too. `repeat-no-randomizer` and `loop-not-marked` stay warnings: a game may pick its takes
or restart a track in code the static scan cannot see. Before the lock, all of it is warnings. With a plan, sound.json's
`strict` is ignored. From the lock on, sound changes are mix fixes.

## 5. Verified, and not

Checked while building: the tables and sound.json with `tests/Test-Audio.ps1` (a family of five steps with a brighter,
louder take against its golden one, a voice line 10 LU over its house level, a WAV music cue, a UI file over its length,
a check turned off, an exception, strict without and with a plan). Not yet measured: how the levels in the tables compare
with what a listener hears; the numbers are the kit's starting points.
