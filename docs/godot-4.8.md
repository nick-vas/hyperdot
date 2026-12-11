# Godot 4.8: what changed for a game, measured

The research behind the kit's move from Godot 4.7.2 to 4.8.0 and the `doctor` checks that came with it, gathered on
2026-12-11 with the 4.8-stable and 4.7.2-stable builds (mono and standard) on Linux, and .NET 10.0.405. Each row was run
on both versions unless it says it was read.

## Sources

| Source | What it gave |
|---|---|
| [Upgrading from Godot 4.7 to 4.8](https://docs.godotengine.org/en/4.8/tutorials/migrating/upgrading_to_godot_4.8.html) | .NET 10 as the new minimum; the removed and changed APIs; new defaults for new projects |
| [Godot 4.8 release page](https://godotengine.org/releases/4.8/) | The new features (fullscreen shortcut, device orientation, long press, Trail3D, Android AAR export and others) |
| `GodotSharp/Api/*/GodotPlugins.runtimeconfig.json` of the 4.8 mono build | `net10.0` with `rollForward: LatestMajor` (4.7.2: `net8.0`) |
| `platform/android/export/export_plugin.cpp` at `4.8-stable`, read | The prebuilt Android template checks for `net10.0` (`net9.0` at `4.7.2-stable`) |

## Measured

| What | 4.7.2 | 4.8.0 | What the kit does |
|---|---|---|---|
| A C# game on `Godot.NET.Sdk/4.8.0` targeting `net8.0` | builds (on 4.7.2's Sdk) | restore stops: `NU1202 Package GodotSharp 4.8.0 is not compatible with net8.0` | `doctor` fails it; `setup` and the action install the .NET SDK the project needs, the newest of its Godot's and its csprojs' (`detect`'s `dotnetVersions[]`) |
| GDScript `func _enter_world()` / `_exit_world()` on a `Node3D` | called | never called, and nothing is printed | `doctor` fails it on 4.8 and warns on 4.7; `_notification` with `NOTIFICATION_ENTER_WORLD` works on both |
| Alt+Enter | nothing | toggles fullscreen: new action `ui_toggle_fullscreen` (Ctrl+Cmd+F too on macOS), `display/window/size/enable_toggle_fullscreen_shortcut` true | `input` skill, `godot-pitfalls` |
| `ui_accept` / `ui_cancel` defaults | Enter, Kp Enter, Space / Escape | the same: still no gamepad button | `ui-accessibility` skill |
| `input_devices/joypads/ignore_joypad_on_unfocused_application` in a project without it | false | false (the upgrade guide: new projects from the project manager set it) | `input` skill |
| `Input.get_device_orientation`, `InputEventScreenTouch.long_press` | absent | present (`GetDeviceOrientation`, `LongPress` in C#) | `input` skill |
| C# Web export | refused | refused: the binary still has "Exporting to Web is currently not supported in Godot 4 when using C#/.NET" | `doctor`, `brief` and the jam plan say Godot 4, not 4.7 |
| `project.godot` input events | one line, `"key":value` | several lines, `"key": value` | `doctor`'s gamepad-binding check reads both |
| GUT 9.7.1 (made for 4.7; no 4.8 release yet) | passes | passes the GDScript example's 13 tests | the kit installs 9.7.1 for 4.8 until GUT ships one |
| The kit's examples (`test`, `doctor`) | green | green: C# 633 .NET tests, GoDotTest, GUT, flows, smoke, data; GDScript validate, architecture, GUT 13/13, flows, smoke | |

## Upgrading a game

1. Move `Godot.NET.Sdk/4.7.x` to `4.8.0` and `<TargetFramework>` to `net10.0` in the game csproj (an Android
   `TargetFramework` condition too: the prebuilt template wants `net10.0`), and install the .NET 10 SDK.
2. Open the project once in 4.8 and commit what the editor rewrites (`config/features`, input events in the new format).
3. Run `doctor`: it names what still points at 4.7 (the Sdk pin, workflow `godot-version` pins, add-ons whose
   `compatibility_maximum` is 4.7, `_enter_world` overrides).
4. Run `test`. A GUT the kit installed stays on 9.7.1; one you committed yourself is yours to update.
