# Prototypes for design 12

Tried on Godot 4.8 for Linux with the released add-ons. Copy the kit's `water/`, `atmosphere/wind.gd` and
`world/road_ribbon.gd` templates to `kit/`, `xr_rig.gd` and `xr_math.gd` to the project's root, the add-ons to
`addons/`, and GUT to `addons/gut`. Autoloads: `SoundManager`, and `Trace` for the trace.

- `joins/`: the adapters. `test/test_joins.gd`: 15 GUT tests over them, all without a display. Run them with
  `hyperdot.ps1 test -Runners validate,gut`.
- `joins/bag_save.gd`: the only way a game should load a GLoot bag from a save. It passes on plain values only.
- `river_check.gd`, run with `--script` on a display (software Vulkan is enough): a box floating on Rillwake's water.
- `road_time.gd`: build times. `levels/`: scenes for the fence, the sky, the hitches and the exported pack.
- `kit-fixes.patch`: the three lines changed in the kit, for `git apply`. Tried in a copy.

Not in here: the add-ons themselves, C# twins, and anything tried on Windows, a phone, a headset or a real graphics card.
`Read-BenchTrace.ps1` needs Google's `trace_processor_shell`, and `flowing_water.gd` needs Rillwake.
