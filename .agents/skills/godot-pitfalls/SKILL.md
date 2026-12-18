---
name: godot-pitfalls
description: Use when a Godot 4.x project works in the editor but fails or misbehaves in CI, exports or release builds.
---

# Pitfalls we hit (and the fix)

| Symptom | Cause | Fix |
|---|---|---|
| Export "succeeds" but the game has no C# code, or says *no solution file was found* | `.sln` is not next to `project.godot` | Set `dotnet/project/solution_directory` under `[dotnet]` in `project.godot` (`init` does it; `doctor` flags it) |
| Release build contains test code, or fails to compile | Test packages referenced in the game csproj for all configurations; test folders not excluded | Gate packages on `Configuration != 'ExportRelease'` and `<Compile Remove="test/**;gdunit4_testadapter*/**">`; put `test/*, addons/gut/*, gdunit4_testadapter*/*` in the preset's `exclude_filter` |
| Release build breaks on `gdunit4_testadapter_v5/` | gdUnit4Net generates that folder inside the project | `.gitignore` it and exclude it as above |
| `[RequireGodotRuntime]` test missing from coverage | It runs inside the Godot process; coverlet only sees the host | Use GoDotTest for in-engine coverage; keep pure logic in plain classes |
| `[RequireGodotRuntime]` test hangs or errors outside the kit | `GODOT_BIN` / `--headless` not set in `.runsettings` | Let the kit write it (`test -Runners dotnet`) |
| Command exits 0 but printed `ERROR:` | Godot's exit code ignores script errors | The kit scans logs and fails; do not trust a raw `godot --headless` exit code |
| Flag has no effect | Godot ignores unknown CLI flags silently | Check spelling against `godot --help` for the pinned version |
| GUT parse errors after upgrading Godot | `addons/gut` from the previous Godot minor | The kit stamps and reinstalls its own copy; if you committed GUT yourself, update it |
| Tests pass locally, CI uses another Godot | `Godot.NET.Sdk/x.y.z` in the csproj decides the version | Pin it; `detect -Json` shows `godotVersion` |
| Wrong Godot binary mixes steps | `GODOT_BIN` from a previous step | Unset it or let the kit install; installed builds are marked `HYPERDOT_INSTALLED=1` |
| `-Results .` deletes work | `-Results` is wiped each run | The kit refuses the project folder, cwd, their parents, and a folder inside the project it did not make (`unsafe-results-dir`) |
| Zero tests "passes" | A runner that finds nothing is misconfigured | The kit fails it; wire the framework instead |
| Windows build zip not executable on Linux | Zip lost the exec bit | The release tool re-adds it for ELF binaries |
| A debug scene path works in the editor but the exported build ignores it | Release exports ignore scene paths on the command line | Make debug entry points user flags after `--` (`OS.GetCmdlineUserArgs()`); pass them with `-GameArgs` (`automation-hooks`) |
| A check for kit runs in `OS.GetCmdlineArgs()` never matches | Godot strips its own flags (`--headless`, `--path`, `--quit-after`, `--write-movie`) from that list; only `-s`/`--script` stays (tested 4.7.2) | For any kit run, `OS.GetEnvironment("HYPERDOT_RUN") == "1"` (the kit sets it on every program it starts, `saves`); otherwise `DisplayServer.GetName() == "headless"` for headless runs and `OS.HasFeature("movie")` for recordings; a game's own flags go after `--` |
| A C# library's hot path (a server tick, pathfinding, a simulation) is several times slower than expected, in kit runs and in `bench` | Godot builds and runs a C# game in Debug, and a plain library the game references inherits it: no optimisation (`doctor` says so, INFO) | Set `<Optimize>true</Optimize>` in that library's csproj for every configuration, and measure before and after |
| Restore fails after moving to Godot 4.8: `NU1202 Package GodotSharp 4.8.0 is not compatible with net8.0` | 4.8's C# needs .NET 10; the upgrade moved the `Godot.NET.Sdk` pin but not `<TargetFramework>` | `net10.0` in the game csproj and the .NET 10 SDK (`doctor` fails it; the kit installs the SDK the project's frameworks need) |
| A `_enter_world()` or `_exit_world()` in GDScript stopped running on 4.8, with no error | 4.8 removed those Node3D callbacks (4.7.2 still calls them) | `_notification(what)` with `NOTIFICATION_ENTER_WORLD`/`NOTIFICATION_EXIT_WORLD`, which works on both (`doctor` fails it on 4.8) |
| IK or procedural animation code from a tutorial uses `SkeletonIK3D`, `set_bone_global_pose_override` or overrides `_process_modification()` | Written before 4.3, when `SkeletonModifier3D` took over; all still run on 4.8 but are deprecated (`doctor` warns) | An IK modifier (`TwoBoneIK3D` for limbs, 4.6), `set_bone_global_pose` from your own modifier, `_process_modification_with_delta` (`animation`, rigging.md) |
| After IK or a ragdoll, a script reads the hand or foot where the animation put it, not where it ended up | A modifier's result lasts only until the frame is drawn; between frames `get_bone_global_pose` returns the pose without the modifiers (tested 4.8) | Read it inside `Skeleton3D.skeleton_updated` |
| After switching to filmic or ACES a sky, a lamp and a lit wall are the same flat white; Reinhard looks just like linear | Godot's `tonemap_white` is 1: filmic and ACES clip everything from 1 up, and Reinhard at white 1 is linear (tested 4.8) | Raise `tonemap_white` (6 to start) or use AgX, then set exposure on a grey card (`godot-shaders-vfx`, post-processing.md) |
| Changing the camera's aperture, shutter or ISO changes nothing | Physical light units are off (the default): then only `exposure_multiplier` and `tonemap_exposure` expose; f-stop, shutter and ISO were tested (4.8) | Use those, or turn on `use_physical_light_units` and light in lux |
| An unshaded shader is darker, bloom is missing, or a Compositor effect does nothing, only on the web or under Compatibility | Compatibility takes an unshaded shader's `ALBEDO` as displayed (0.5 shows 128, not 188), glows only emissive surfaces, and skips Compositor effects without a warning (tested 4.8) | Check the scene under Compatibility with `shot`; make what should glow emissive; build screen effects as `canvas_item` screen shaders (`godot-shaders-vfx`, post-processing.md) |
| Hair, a tail or a cape whips across the screen after a respawn or teleport | `SpringBoneSimulator3D` swings towards the new place: a 1 m jump left the tip 0.96 m behind for 0.67 s (tested 4.8) | `reset()` on the simulator right after moving the character |
| Alt+Enter switches the window mode on 4.8 | 4.8's new `ui_toggle_fullscreen`, on by default | Turn off `display/window/size/enable_toggle_fullscreen_shortcut` if the game binds Alt+Enter or has its own toggle (`input`) |
| Exports fail or behave oddly after an upgrade | Editor, `Godot.NET.Sdk/x.y.z` and export templates differ | All three must match; the kit installs the matching templates into the editor's own folder (`%APPDATA%\Godot\export_templates\<version>.mono`) |
| Notes or design PDFs inside the export | A preset's `include_filter` matches them (by default Godot exports resources only) | `doctor` warns; add `*.md, *.pdf` to the exclude filter or narrow the include filter |
| Movie-writer frames are the wrong size | The movie writer is tied to the startup window size | Use `shot -Resolution`, or save `GetViewport().GetTexture().GetImage()` after `RenderingServer.FramePostDraw` |
| Screenshot of a headless run is empty | Headless draws nothing | Run `shot` with a display (a virtual one on Linux) |
| Engine crashes on exit (`corrupted size`, exit 134) after adding a custom monitor | The monitor's callable outlives its node | `Performance.RemoveCustomMonitor` in `_ExitTree` |
| `Leaked instance dependency` and `N ObjectDB instances were leaked at exit` after building a `MultiMesh` from asset scenes | A scene instantiated only to read its mesh is never in the tree, so nothing frees it | `inst.Free()` once the mesh is read (tested, 4.7.2); or load the `Mesh` resource directly |
| C# game: `FATAL: Condition "csharp_lang && !csharp_lang->script_bindings.is_empty()"` at exit (exit 134) | C# wrappers still bound when the engine tears down | Free throw-away instances first (above). One game stopped it with `GC.Collect(); GC.WaitForPendingFinalizers();` in the main scene's `_ExitTree`; a minimal 4.7.2 project did not reproduce the crash, so this is reported, not proven. The kit's runners treat it as a warning once every check was judged |
| `N resources still in use at exit` in a headless run | Usually the dummy audio driver at shutdown; harmless there | If it fails your runs, set `HYPERDOT_IGNORE_ERRORS='resources still in use at exit'`; investigate if it also appears with a real audio device |
| `ERR_CANT_OPEN` from `audio_driver_alsa` on a server or CI machine | No sound device | `bench` and `shot` already use the dummy audio driver; pass `--audio-driver Dummy` to your own runs |
| V-Sync on, yet thousands of FPS | The driver ignores V-Sync (seen: Compatibility renderer on NVIDIA) | Try Mobile on Vulkan with `fallback_to_opengl3`; cap `Engine.MaxFps` at the refresh rate as a safety net (`performance`) |
| A one-way platform blocks the wrong direction | One-way shapes block motion along their local +Y | Rotate the body 180 degrees to block upward motion |
| A scene script's class is not found | Scripts attached to scenes need file name = class name | Extra `partial` Godot classes in one file are fine when you create them with `new` |
| Banding blobs in a posterized look, dark additive particles | Posterize plus soft fog; fog applied to additive materials | Reduce fog softness under posterize; disable fog on particle materials |
| Build tools or test kits end up inside the exported game | Godot imports and exports every resource under the project folder, `.gd` scripts included | Keep tooling outside the project folder, or put an empty `.gdignore` file in its folder (this kit ships one) |
| `xvfb-run` output is not valid JSON | `xvfb-run` merges the command's stderr into stdout | Start `Xvfb :99 &` yourself and set `DISPLAY=:99` |

When in doubt: `doctor -Json`, then `test -Json`.
