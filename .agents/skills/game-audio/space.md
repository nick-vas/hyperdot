# Sound in space: distance, panning, Doppler, rooms, occlusion, footsteps, soundscapes (Godot 4.8)

Measured by `tests/Test-AudioSpace.ps1` under Movie Maker (Godot mixes frame by frame, the same every run): a 440 Hz
tone, levels in dB against the same tone on a plain `AudioStreamPlayer`, per channel. Templates:
`${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/audio/` (`footsteps.gd`, `soundscape.gd` and their C# twins `Footsteps.cs`,
`Soundscape.cs`, held by `tests/Test-AudioSpaceCs.ps1`).

## 1. Distance and panning (`AudioStreamPlayer3D`)

| `attenuation_model` | Per doubling of distance past `unit_size` |
|---|---|
| `ATTENUATION_INVERSE_DISTANCE` (default) | 6.02 dB |
| `ATTENUATION_INVERSE_SQUARE_DISTANCE` | 12.04 dB |
| `ATTENUATION_LOGARITHMIC` | 13.86 dB |
| `ATTENUATION_DISABLED` | none |

- **A sound in front is 3 dB down in each ear** (-3.01 dB at `unit_size`): the centre of the pan.
- **Godot's defaults hide the distance up close.** With `unit_size` 10 and `max_db` 3 a centred sound is 0 dB out to
  about 7 m (`max_db` caps it, less the centre's 3), then -1.07 dB at 8 m, -9.03 at 20, -15.05 at 40. For a small
  sound (footsteps, a ticking clock) set `unit_size` to 1 or 2 m so walking away from it is heard.
- **`max_distance`** (0, off, by default) fades on top of the model by 20 log10(1 - d / max): -2.5 dB at a quarter of
  it, -6 at half, -12 at three quarters, silent past it. Set it from each sound's audible range in the GDD.
- **The distance filter**: a high shelf from `attenuation_filter_cutoff_hz` (5000) down to `attenuation_filter_db` (-24)
  with distance. A 6 kHz tone loses nothing at 10 m, about 22 dB at 40 m and 26 at 160; 200 Hz is untouched. Set
  `attenuation_filter_db` to 0 for a cue that must stay bright far away.
- **Panning**: a sound 2 m to the right is -7 dB left and -1 dB right at `panning_strength` 1 (the default, scaled by the
  project's `audio/general/3d_panning_strength`, 0.5); 0 gives -3 dB both sides, 2 silences the left.

## 2. Doppler

Off by default. The moving sound's own `doppler_tracking` (on its `AudioStreamPlayer3D`) is what shifts the pitch:
measured, tracking on the player alone shifts it as much as on the player and the camera, on the camera alone not at
all. Set it on the `Camera3D` as well when the listener moves fast (a vehicle's camera), so its speed counts too (not
measured). `DOPPLER_TRACKING_PHYSICS_STEP` for what moves in `_physics_process` (bodies, vehicles),
`DOPPLER_TRACKING_IDLE_STEP` for what moves in `_process` (Godot's documentation; the measurement used physics). Measured
at 34.3 m/s, a tenth of the speed of sound, straight at the camera and away: 440 Hz is heard at about 489 Hz coming
(488.9 by 343 m/s) and about 400 going (400.0), within 2 Hz run to run; with tracking off, 440 both ways. A teleport or
a camera cut is one step of enormous speed: turn tracking off across it.

## 3. Rooms: reverb buses

An `Area3D` with `reverb_bus_enabled`, `reverb_bus_name` and `reverb_bus_amount` changes what a sound inside it goes
to. Two traps, both measured:

- **`area_mask` is 0 on every `AudioStreamPlayer3D`**, so no area reaches it: set it to the areas' collision layer.
- **Inside the area the sound goes to the reverb bus instead of its own bus**, at `reverb_bus_amount`: at 0.5 it is
  6 dB quieter (-6.02 dB) and nothing reaches the player's own bus. So the reverb bus carries the dry sound: an
  `AudioEffectReverb` with `dry` 1 (its default) and the room's `wet`, `reverb_bus_amount` 1, and the reverb bus sent to
  the bus the sound belongs on (SFX), not Master, so the volume settings still apply. One bus per kind of space (Cave,
  Hall, Small room), tuned by ear with `room_size`, `damping` and `wet`.

`audio_bus_override` and `audio_bus_name` reroute the sound to another bus without the reverb logic;
`reverb_bus_uniformity` above 0 spreads the reverb from the area's nearest point to the listener (not measured).

## 4. Occlusion

The ray cast in `SKILL.md` §4 decides when a wall is between the listener and the sound. Route the occluded sound to an
`Occluded` bus with an `AudioEffectLowPassFilter` at 800 Hz (sent to SFX): measured, 200 Hz loses under 1 dB and 4 kHz
about 29 dB, the muffled sound of a wall. Change the bus only when the ray's answer has held for a few physics frames,
so a pillar passing does not flutter it.

## 5. Footsteps by surface

`footsteps.gd` (`Footsteps.cs`) at the character's soles, with an `AudioStreamPlayer3D` and one stream per surface (an
`AudioStreamRandomizer` each, `SKILL.md` §3): every `stride` metres (0.7 m walking) a ray down finds the collider and
plays its surface. The surface comes from, in order: a `surface` metadata on the collider; a `GridMap` cell's item name in
its `MeshLibrary`; the first of the collider's groups that has a sound; its `physics_material_override`'s
`resource_name`; else `default` (a collider named several ways takes the first, measured). Off the ground the ray finds
nothing and no step plays. Measured: 33 steps over 23.5 m of floor at the 0.7 m stride, each with the sound of the floor
named each of those ways, none over a 2 m gap.

- `Footsteps.surface_of(collider, point, keys)` is static: bullet holes, sparks and dust read the same table, so a wooden
  floor sounds and looks like wood everywhere.
- An animated character steps with its feet: set `stride` to 0 and call `step()` from an `AnimationPlayer` method track
  at each foot-down.

## 6. Ambient soundscapes

`soundscape.gd` (`Soundscape.cs`): beds that loop under everything (each starts at a random point, so two layers never
line up the same way twice; each stream must loop), and one-shots at random times (`interval_min`, `interval_max`) and
places (`distance_min` to `distance_max` around the listener, `height_min` to `height_max` above it) on a pool of
`voices` players, so they never stack, and after a hitch (a level load) one plays, not the ones it skipped. Measured
over 120 s with the defaults (4 to 12 s, 5 to 20 m, 0 to 6 m): 14 one-shots, each inside those ranges, and the same ones
with the same `random_seed`. Set `bus` to the game's ambience or SFX bus (it is `Master` until then). Put a soundscape
per area and fade the beds' volume as the player crosses between them.

## 7. Procedural sound

`AudioStreamGenerator` with `get_stream_playback().push_frame()` (or `push_buffer`) plays samples a script writes each
frame (engines, wind that follows speed); keep `buffer_length` short (0.1 s) and fill `get_frames_available()` frames per
frame. For designed effects, the kit's `sfx` command synthesises them offline (`SKILL.md`). Not measured here.

## 8. Not in Godot 4.8

| Asked for | Not in Godot 4.8 | Instead |
|---|---|---|
| HRTF (binaural) | No | Panning and the distance filter. `godot-steam-audio` (HRTF) is archived; `doctor` warns about it (`addons-status.json`) |
| Ambisonics | No | Beds in stereo; a middleware route below |
| Convolution reverb | No: `AudioEffectReverb` is algorithmic | A middleware route below, or a GDExtension |
| Sound propagation through portals | No | The ray cast in §4 and an `Occluded` bus |

Middleware, checked on 2026-12-18 from their repositories (neither is in `addons-status.json`, so check its newest release
for Godot 4.8 before adopting it):

| Route | Integration | Licence |
|---|---|---|
| FMOD Studio | `utopia-rise/fmod-gdextension` (newest release built for Godot 4.5, FMOD 2.04) | The integration MIT; FMOD itself closed source, licensed by Firelight Technologies |
| Wwise | `alessandrofama/wwise-godot-integration` (Audiokinetic) | The integration MIT; Wwise itself closed source, licensed by Audiokinetic |

Both engines are free for small budgets and paid per game (FMOD) or per platform (Wwise) above them; the limits and
prices change, so read the vendor's licensing page before choosing. The game ships the vendor's binaries, registers the
project with the vendor and credits it (`credits`).
