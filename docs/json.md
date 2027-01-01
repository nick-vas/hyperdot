# JSON output (`-Json`)

Every command takes `-Json`. The process's stdout then holds **exactly one JSON document**; all logs, Godot output and
progress go to stderr. Exit code: 0 when `ok` is true, 1 otherwise. Parse stdout, ignore stderr unless you need the
raw log.

```powershell
pwsh -NoProfile -File ci/godot/hyperdot.ps1 test -Json 2>$null | ConvertFrom-Json
```
Add `-Quiet` when an agent reads the output: Godot's and dotnet's output then goes only to the run log (see `log`
below) and stderr carries just the kit's own lines, about 1 KB instead of 7 to 16 KB per test run on the examples.

Arguments the kit cannot use give `invalid-arguments` in JSON too, with a message naming the parameter, the value and
what it takes: a command not in the `command` list below, a value outside a parameter's set (`-Do`, `-Mcp`,
`-Profile`, `-PluginSource`, `-Retry` above 5), a number out of its range (a percentage outside 0 to 100, a negative limit,
`NaN`), a `-Resolution` that is not two whole numbers from 1 to 16384, a `-GodotVersion` not written like a release
(`4.7.2`, `4.8-rc1`), an unknown flag (with the nearest real one), a flag of another command (`soak -BudgetMs`:
"-BudgetMs is for bench, deck, not soak"; a flag a command does not read is refused, never ignored), a word that belongs
to no parameter, an unknown runner, a misspelt sound or a bad environment variable. Two mistakes are still refused by PowerShell before the
script starts, and print no JSON: a flag left without its value (`-Project` as the last word) and a value of the wrong
type (`-Retry abc`, or a whole number too large for 32 bits). Then stdout is empty, the exit code is 1 and stderr says which argument was wrong; treat an empty
stdout with exit code 1 as such an error.

Run it as a child process, as an agent does. The document is written to the process's standard output, so dot-sourcing or calling the script
in-process (`& ./hyperdot.ps1`) will not capture it in a variable.

## Envelope

| Field | Type | |
|---|---|---|
| `schema` | string | `hyperdot/1`. Fields are only ever added within a schema version |
| `command` | string | `test`, `build`, `export`, `setup`, `detect`, `doctor`, `init`, `plan`, `bench`, `shot`, `status`, `audio`, `soak`, `credits`, `sfx`, `playtest`, `help`, `deck`, `telemetry`, `calendar`, `brief`, `promo`, `clip` |
| `ok` | bool | The verdict |
| `error` | object, when `ok` is false | `{ "code": "<stable-code>", "message": "<for people>" }` |
| `log` | string, for `setup`, `build`, `test`, `export`, `bench`, `shot`, `audio`, `soak`, `credits`, `deck` | Path of the full run log, `hyperdot.log` in the command's results folder: `-Results` (default `test-results`; `bench-results`, `soak-results`, `audio-results` and `deck-results` for those commands), or `-Output` for `shot` (default `screenshots`). Search it; don't read it whole |
| `interruptedExport` | object, on any command that reads the project (not `help` or `brief`), only when an `export -GameVersion` was killed and left its version in the game | `version` (the killed export's), `restored[]` (files put back as they were), `edited[]` (files edited since the kill, which are left alone and named on every command until that version is out of them) and `message`, which says what to do ([below](#an-export-that-was-killed)). `version` is `null` when the saved originals could not be read or the files not written |
| `godotFallback` | object, for `detect`, `doctor` and the commands that set Godot up; absent otherwise | The project names a Godot minor (`config/features`) the kit has no version for, so the kit's own is used: `project` (that minor), `used`, `warning`. Absent when the version was chosen (`-GodotVersion`, `GODOT_VERSION`, `GODOT_BIN`), comes from the csproj or is covered ([reference.md](reference.md)); an `export` that finds no templates for your `GODOT_BIN` installs the kit's Godot, so it does report it |

Branch on `error.code`; `message` can change.

## Error codes

| Code | Meaning | Detail field |
|---|---|---|
| `build-failed` | `dotnet build` failed | `diagnostics[]` |
| `import-failed` | Godot import exited non-zero | stderr |
| `engine-errors` | Godot printed `ERROR:`/`SCRIPT ERROR:` (even with exit 0) | `engineErrors[]` |
| `tests-failed` | One or more runners failed or found zero tests | `runnerResults[]` |
| `invalid-quarantine` | `test`: the project's `quarantine.json` is not valid JSON, or an entry lacks a known `runner`, `name`, `owner` or a `yyyy-MM-dd` `until`, or names a runner failure such as `(runner)` | `error.message` |
| `coverage-below-minimum` | Line coverage under `-MinCoverage` | `coverage` |
| `no-coverage` | `-MinCoverage` set but nothing was collected (only `smoke` and other runners that collect none ran) | - |
| `coverage-tool-failed` | `test -Coverage` or `-MinCoverage`: the tests passed, but reportgenerator could not be installed or started, or failed, or the marked copy of a GDScript game did not run the same number of tests (`gut/gut-coverage.log`), so there is no coverage report. When a runner failed too the code is `tests-failed`, and `coverage.error` still says why there is no report | `coverage.error`, `runnerResults[]` |
| `export-failed`, `no-presets`, `preset-not-found` | Export problems; when Godot's export failed, the message ends with its reason (a configuration error such as a missing SDK package, or what apksigner said) | `exports[]` (completed so far) |
| `export-run-skipped` | `export -Run`: every preset was exported, but this machine can launch none of them (a Windows or Linux build needs its own system; a macOS, Android or iOS build is never launched), so nothing shows that a build starts. When some were launched, the run passes and `warnings[]` names the others | `exports[]`, `exports[].run` |
| `export-no-path` | A preset to export has an empty `export_path`; found before anything is built or downloaded | |
| `export-no-keystore` | An Android export found no keystore to sign with (Godot: "Could not find release keystore"). The message names the variables to set (`GODOT_ANDROID_KEYSTORE_RELEASE_PATH`, `_USER`, `_PASSWORD`) and, for a release build, `-DebugBuild` | `engineErrors[]`, `exports[]` |
| `export-template-missing` | An export template for the preset's platform and version is not installed. For Windows Desktop and Linux presets the kit checks the template files itself before the import and the build; other platforms are found out by Godot's export. The path is in the message | `engineErrors[]`, `exports[]` |
| `unsafe-results-dir` | `test -Results` would delete the project or cwd, or a non-empty folder, inside the project or not, that is not from a `test` run: no `summary.json` of one, and no `hyperdot.log` whose first line says so (the log of `build` or `export` proves nothing about the other files); a folder with only a `.gdignore`, `.DS_Store`, `Thumbs.db` or `desktop.ini` counts as empty, and the `.gdignore` is kept. `deck`, `playtest` and `clip`: files that no earlier run of the command made are where it would replace its own: anything else in `deck`'s `textsize/` or `layout/`, anything in `heatmaps/` that the folder's `playtest.json` does not list, a `playtest.json` that is no report or a `playtest.md` without one, a `clip.json` that describes no clip, or a `<name>.mp4`, `.gif` or `.log` when neither the log is Godot's nor `clip.json` names the clip. Nothing is deleted; the message names the files | - |
| `results-busy` | Another run of the kit is using the same results folder: `test`, `build`, `export`, `bench`, `shot`, `clip`, `audio`, `soak`, `deck` and `credits` each keep theirs to themselves until they end, because `test` wipes it and each writes its log there. Nothing was started or changed; wait for the other run, or pass another `-Results` (`shot` and `clip`: `-Output`). A killed run leaves nothing held. `setup` holds nothing, and goes on without a log when the folder is in use | `error.message` (the folder) |
| `doctor-problems` | `doctor` found `FAIL` checks | `checks[]` |
| `gdmerge-not-found` | `init -SceneMerge`: gdmerge is not on PATH; nothing about merges was written | `error.message` |
| `invalid-arguments` | Any command: a parameter or environment variable the kit cannot use (an unknown command, flag or runner, a flag of another command, a value outside a parameter's set, a word that belongs to no parameter, several `-Scene`s for `bench` or `audio`, `-Seconds` of 0 or less, `-Frames` below 1, `-HotspotCell` of 0 or less for `playtest`, any other number outside its range (`$KitArgumentRanges` in `ci/godot/lib/Common.ps1`), `NaN`, a `-Resolution` or `-GodotVersion` of the wrong form, an empty `-TextFile`, `-MaxGrowthMbPerHour` with a `soak` `-Seconds` too short for 3 memory samples, two `sfx` sounds that would share a file, a malformed `-Sweep`, `-Expect` or `-Rounds` (`-Rounds` without `-Sweep`, or outside 1-20) or one on another command, a bad `HYPERDOT_TIMEOUT` or `HYPERDOT_IGNORE_ERRORS`, an out-of-range percentage, a misspelt sound, a setting in one of the game's config files (`layout.json`, `juice.json`...) that is unknown or has a value the kit cannot use); checked before the work starts where it can be | `error.message` |
| `install-needed` | `HYPERDOT_NO_INSTALL=1` is set (the plugin's Stop hook sets it for its own test run) and the run needs something that is not on the machine: Godot, its export templates, a .NET SDK, a NuGet package or GUT. Nothing was downloaded, and the run is not in the history. Run the command without the variable, or `setup` | `error.message` (what is missing) |
| `plan-busy` | `plan -Do ...`: another run has been changing the same `plan.json` for 60 s (a sync that waits for GitHub, for example); nothing was changed. Reading the plan never waits | `error.message` (the plan) |
| `no-plan`, `invalid-plan`, `unknown-gate`, `auto-gate`, `unknown-task`, `wip-limit`, `gate-tasks-open` | `plan` problems (`wip-limit`: too many tasks in `doing`; `gate-tasks-open`: `plan -Do done` on a gate whose linked tasks are not all done, without `-Override`) | - |
| `command-timeout` | a GitHub call of `plan -Do sync` outlived `-TimeoutSec` and was stopped (the message names the call), or `status -SaveStructure` ran out of time and wrote nothing; `status`, `doctor` and a read-only `plan` never fail on it, they return a `partial` result | - |
| `project-credentials`, `project-error`, `project-column-missing` | `plan -Do sync` could not use the GitHub Project (the GitHub CLI missing or refused: sign in with the project scope; a call failed; the Column field lacks an option) | - |
| `invalid-mcp-config` | `.mcp.json` exists but is not valid JSON | - |
| `aseprite-not-found` | `init -McpAseprite` names no Aseprite program (a path to it or to its install folder) | - |
| `bench-over-budget` | `bench`: the 99th-percentile frame time is above `-BudgetMs` | `bench` |
| `bench-over-draw-calls` | `bench -MaxDrawCalls <n>`: the scene averaged more than n draw calls a frame (when `-BudgetMs` is also crossed, that code wins; the message names both) | `bench.drawCalls` |
| `bench-over-load-time` | `bench -MaxLoadMs <n>`: the scene took more than n ms from `load()` to its first frame drawn (after `bench-over-budget` and `bench-over-draw-calls`) | `bench.loadMs`, `bench.loadBreakdownMs` |
| `bench-over-allocations` | `bench -MaxAllocBytesPerFrame <n>`: a measured frame allocated more than n managed bytes on the main thread (`allocations.mainBytesPerFrame.max`; on every thread, `bytesPerFrame.max`, when the game does not register `hyperdot/allocated_bytes_main`; 0: any byte at all). The runtime's own threads (its background JIT compiler) can allocate a few KB in a frame of a scene that allocates nothing, so a count on every thread would fail a 0 limit at random; garbage a frame hands to worker threads is not judged, and `allocations.otherThreadsWarning` names it. The message gives how many frames allocated and the worst three, with the main thread's share, and points to the architecture runner's `per-frame-alloc` rule (after `bench-over-load-time`) | `bench.allocations` |
| `bench-scene-replaced` | `bench -Scene <scene>`: measured frames were in another scene, or in none (a boot autoload or the scene's own `_ready` sent the game elsewhere). Without `-Scene`, or when `-Expect` was given and met, it is the warning `bench.sceneWarning` instead. Such a run adds no `bench.csv` row. Checked after the engine error check and before `bench-size`, `bench-subject-missing` and every limit | `bench.scenes[]`, `bench.sceneReplacedAt` |
| `bench-size` | `bench -Resolution <WxH>` with a window: the window had another size in a measured frame (a settings autoload restoring a saved size or fullscreen, a screen too small; a project whose own setting is fullscreen or maximized gets a window of that size and does not fail). Such a run adds no `bench.csv` row | `bench.resolution`, `bench.sizeMatches` |
| `bench-failed` | `bench` could not load the scene, Godot exited non-zero before printing its result, no result was printed, or no frame was measured (an exit after the result, either way, is `lateExit`, a warning) | `error.message` |
| `bench-sweep-failed` | `bench -Sweep`: the run for one or more values (or rounds of `-Rounds`) could not be measured or did not meet `-Expect` (its own code: `bench-failed`, `engine-errors`, `gpu-validation-errors`, `bench-scene-replaced`, `bench-size`, `bench-subject-missing`...); every value still ran, and a value over a limit is not a failure | `sweep.rows[]` (`ok`, `code`, `message`, `rounds[]`) |
| `bench-subject-missing` | `bench -Expect <subject>=<count>[@<percent>]`: the run did not measure its subject: fewer than `count` members of the group were drawn (or the monitor read less; with `=sweep`, other than exactly the value) in more than the allowed share of samples, the group had no member, or the game never registered the monitor. Such a run adds no `bench.csv` row. Checked after the engine error check and before `bench-over-budget`, whose numbers are about a scene without the subject | `bench.subjects[]` |
| `shot-failed` | `shot` could not load a scene or save an image, or Godot exited with an error or hit `HYPERDOT_TIMEOUT` before its last picture (an exit after it, either way, is `lateExit`, a warning) | `shots[]` (pictures that did work) |
| `shot-flow-failed` | `shot -Flow`: a step of a flow failed (the message names the flow, the step and why) or the game quit before its end, so the pictures after it do not exist | `shots[]` (the pictures taken before it, and last one of the screen when the step failed, with `failed: true`) |
| `deck-failed` | `deck`: one or more of its parts (`textsize`, `layout`, `shot`, `bench`) failed; every part still ran | `deck.parts[]` (each part's own `code`) |
| `gpu-validation-errors` | `bench`, `shot` or `export -Run` with `-GpuValidation`: the graphics API's validation layer reported errors (Vulkan VUIDs such as `VUID-vkCmdDispatch-format-07753`); checked before the engine error check, which then leaves those lines out | `gpuValidation` (`exports[].gpuValidation` for `export`) |
| `no-gpu-validation` | `-GpuValidation`, but nothing was validated: the project renders with OpenGL (the Compatibility renderer), the run was headless, or Vulkan's validation layer is not installed (Linux: `vulkan-validationlayers`; Windows, macOS: the Vulkan SDK) | `gpuValidation.driver`, `gpuValidation.layerLoaded` |
| `soak-failed` | `soak`: a process exited early, never printed `[soak] ready`, or printed `[soak] fail` | `soak.processes[]` |
| `soak-leak` | `soak`: a process's memory grew faster than `-MaxGrowthMbPerHour`; when the process printed no heap metric of its own, the message suggests one (`[soak] metric managed_heap_after_gc_mb`), since a runtime that only holds what it freed (.NET's GC) grows too; when it did, the message shows how that heap metric grew over the same window | `soak.processes[].memoryMb`, `soak.processes[].metrics`, `soak.processes[].metricGrowth` |
| `soak-metric-growth` | `soak -MaxMetricGrowth name=limit`: a `[soak] metric` grew faster than its limit per hour in a process (the smallest of its three slopes, as for memory) | `soak.processes[].metricGrowth` |
| `soak-unclean-stop` | `soak -RequireCleanStop`: the server did not quit with 0 within `-StopGraceSeconds` of SIGTERM, or of its stop file appearing with `-StopByFile` | `soak.stop` |
| `web-run-failed` | `export -Run`: a Web build's page (the preset's `export_path`, whatever its name) did not load or did not start in a browser, or printed a page error, failed request, console error or Godot `ERROR`/`SCRIPT ERROR` | `webRuns[]` |
| `no-browser` | `export -Run` of a Web preset: Node.js, the playwright package or the browser is missing | `webRuns[].errors` |
| `shot-changed` | `shot -Baseline -MaxChangedPercent <n>`: a picture differs from its baseline by more than n% of pixels, or changed size. With `shot-tolerances.json` in the `-Baseline` folder, a picture has more pixels in a band than its rule allows (or, with no rule, any pixel 3 or more off, or `-MaxChangedPercent` when given); the message names the picture, the band and the rule's `reason` ([shot-tolerances.md](shot-tolerances.md)) | `shots[].compare.tolerance` |
| `shot-no-baseline` | `shot -Baseline` with `-MaxChangedPercent` or a `shot-tolerances.json` in the folder: no picture of the run has a baseline there (an empty or wrong folder, a renamed scene or shot step, or baselines taken with `-NameBySize` and compared without it or at another size), so nothing was compared; the message names the pictures looked for and those the folder has. When only some have none, the run is judged on the others and `warnings[]` names them. [shot-tolerances.md](shot-tolerances.md) says how to make the baselines | `shots[].compare.baseline` |
| `shot-size` | `shot -Resolution <WxH> -RequireResolution`: a picture is not that size; the message names the cause of each (a scene that set the window or content scale, the size carried over from it, the window at startup, or the stretch aspect keep rendering at the base size) | `shots[].requested`, `shots[].sizeMatches`, `shots[].sizeCause`, `shots[].window` |
| `shot-expect-unmet` | `shot -Expect monitor:<name>=<number>` (or `=option` with `-Options`): as a picture was taken, the game's Performance monitor read another number, or was never registered: the game did not act on its flag, and the picture is of something else. Checked after the pictures' size and before what they show | `shots[].expect[]` |
| `shot-text` | `shot -Locale`/`-Pseudo` found text that is cut off, off screen or missing glyphs | `shots[].text` |
| `shot-off-palette` | `shot -MaxOffPalettePercent <n>`: more than n% of a picture is in colours off the palette in `docs/STYLE.md` (with `-Options`, 5% by default when the guide has a palette) | `shots[].palette` |
| `shot-subject-missing` | `shot -Options`: an option's picture has nothing drawn by the `hyperdot_subject` group | `options.rows[].subject` |
| `shot-subject-small` | `shot -Options`: the subject covers less than `-MinSubjectPercent` (5) of an option's picture, too little to judge | `options.rows[].subject.percent` |
| `shot-options-out-of-range` | `shot -Options`: the subject's median L* is outside its palette group's ramp in `docs/STYLE.md`, widened by `-RampTolerance` (10) | `options.ramps[]`, `options.rows[].subject.lightness` |
| `shot-options-alike` | `shot -Options`: less than `-MinOptionDifference` (3) percent of the subject differs between two options | `options.rows[].closest`, `options.rows[].changedPercent` |
| `no-palette` | `shot -MaxOffPalettePercent` or `-Palette`, or `palette`: the project has no `docs/STYLE.md`, or its `## Palette` table has no `#RRGGBB` colours; checked before Godot starts | `palette.problem` |
| `no-display` | `bench` (without `-Headless`), `shot`, `audio -Mix` or `clip` on Linux with no display server; start a virtual one (`Xvfb :99 &`, `export DISPLAY=:99`), not `xvfb-run`, which mixes stderr into stdout and breaks `-Json` | - |
| `no-ffmpeg` | `audio` and `clip` need ffmpeg on the `PATH` | - |
| `clip-failed` | `clip`: Godot exited non-zero while recording (a scene that does not exist, a crash) before its last frame, ffmpeg could not encode the recording, or the game ended within `-Skip` (a Godot stopped after its last frame is `lateExit`, a warning) | `error.message` |
| `audio-failed` | `audio`: ffmpeg could not read a sound file, or Godot could not start the scene or exited non-zero while recording the mix (a Godot stopped after it printed the mix is `lateExit`, a warning) | `error.message` |
| `audio-silent` | `audio -Mix`: the recording is silent (nothing played) | `audio.mix` |
| `audio-clipping` | `audio -Mix`: the mix's true peak is above -1 dBTP | `audio.mix` |
| `audio-off-target` | `audio -Mix`: the mix's integrated loudness is more than 2 LU from `-TargetLufs` | `audio.mix` |
| `audio-style` | `audio`: warnings left after the audio lock (plan.json's `beta.audiolock` done, or sound.json `"strict": true` without a plan) | `audio.warnings`, `audio.style` |
| `no-asset-manifest` | `credits`: the project has no `assets.json` | - |
| `credits-invalid` | `credits`: an entry lacks what its licence needs, or its licence cannot ship in a sold game (the files are still written) | `credits.errors[]` |
| `credits-not-generated` | `credits`: a `CREDITS.md`, `credits.json` or `THIRD-PARTY-NOTICES.txt` in the output folder was not written by the kit (or is a `CREDITS.md` without the "generated" comment that differs from the `credits.json` beside it), so none of the three is written; put what it credits into `assets.json` and rename or remove it, or, except for the notices, which `export` ships from the project folder, pass `-Output` | `error.message` |
| `engine-notices-failed` | `credits`: Godot exited with an error, or wrote no notices, when asked for the engine's notices; nothing is written, so an earlier `THIRD-PARTY-NOTICES.txt` is kept (Godot's MIT text must ship with the game) | `error.message` |
| `no-playtest-sessions` | `playtest`: the sessions folder (`-Sessions`, default `<project>/playtests/sessions`) does not exist or holds no telemetry batch | `error.message` |
| `no-playtest-events` | `playtest`: batches were read, but none of their events could be counted: another `v` or fields than the schema's, names that are not in it, or no events at all. No report is written; the message has the most common reason | `playtest` (`invalid[]`, `invalidEvents`, `otherEvents`) |
| `invalid-playtest-schema` | `playtest -Schema`: the file is not JSON, has no `events`, or an event or field is malformed (a `v` below 1, an unknown key or `kind`, a number without `min` and `max`, an empty `allowed`, a `level` that is not a label); every problem is named | `error.message` |
| `invalid-playtest-config` | `playtest`: `playtest.json` is not valid (an unknown setting, at the top or of a level, a bad cell, plane or bounds, an image without bounds or missing), a level's screenshot is not a PNG it can read (8-bit, not interlaced), or a level's grid would exceed 2048 cells a side | `error.message` |
| `shallow-checkout` | `export -GameVersion auto` in a shallow clone, which has neither the tags nor the commits to count (actions/checkout fetches one commit unless `fetch-depth: 0`); checked before Godot is set up. No version is guessed | `error.message` |
| `unknown-godot-version` | The Godot version or export templates to download do not exist for this system (HTTP 404), so there is no retry; the version comes from `-GodotVersion`, else `Godot.NET.Sdk` in the `.csproj`, `GODOT_VERSION` or `config/features` | `error.message` (the URL) |
| `download-failed` | Godot or its export templates could not be downloaded after four attempts (an HTTP error other than 404, no network): the network or the server, not the project; retry later | `error.message` (the URL and the last error) |
| `checksum-mismatch` | A downloaded Godot editor or export-templates archive does not match the SHA-512 Godot publishes in `SHA512-SUMS.txt` beside the release; the file is deleted. Retry; if it repeats, the file is being altered on the way or the mirror is wrong. A release with no `SHA512-SUMS.txt`, or one that does not list the archive, is used with a note instead | `error.message` (the expected and actual sums) |
| `install-busy` | Another run on the same machine has been installing the same Godot for longer than `HYPERDOT_TIMEOUT`; the two take turns, so this is a stuck or very slow install, not the project; stop it or wait, then retry | `error.message` (the lock file) |
| `export-busy` | `export -GameVersion`: another one of the same project has been running for longer than `HYPERDOT_TIMEOUT`. Both change `project.godot`, so they take turns; wait for the other or stop it, then retry | `error.message` |
| `calendar-unavailable` | `calendar`: none of the sources asked for could be read: no network and no cached copy (with `-Offline`, nothing cached), every page failed, or only `lootradar` was asked for and there are no comparables. One source failing is a warning, not this | `calendar.sources[]` (`error` each) |
| `promo-no-git` | `promo`: the project is not in a git repository, or `git log` failed; the brief reads the commits | `error.message` |
| `promo-no-workflow` | `promo`: no workflow in `.github/workflows` calls the kit's `godot.yml` (run `init`), or none of its jobs has `uses: .../godot.yml` where it can be read, so there is no check name (`<job> / Test`) to gate the brief on | `error.message` |
| `promo-no-repository` | `promo`: neither `GITHUB_REPOSITORY` nor a github.com `origin` remote names the repository | - |
| `promo-no-token` | `promo` without `-DryRun`: no `GITHUB_TOKEN` (or `GH_TOKEN`) to open the issue and tag the commit; the workflow passes `github.token` | - |
| `promo-settings` | `promo`: `docs/promo.json` is not valid JSON, has an unknown setting, a channel other than `discord`, `bluesky` and `steam`, a hashtag that is not `#word`, hashtags over 100 characters together, a non-boolean `ai` or `calendar`, or an empty `model` | `error.message` |
| `promo-tag-exists` | `promo`: the tag this brief would make (`mkt/N`) is already on GitHub but not in the clone, whose tags are stale (`git fetch --tags`); checked before anything is written | `error.message` |
| `promo-api` | `promo`: a GitHub API call failed (reading checks, pull requests or the open briefs, opening the issue, or tagging after the issue was opened: the message then says to create `mkt/N` by hand). A failed close of last week's brief is a warning, not this | `error.message`, `promo` |
| `brief-missing` | `brief`: no `docs/brief.json` in the folder (start one with `brief -Do start -TextFile <file>`), or it is not a brief | `error.message` |
| `brief-exists` | `brief -Do start`: the folder already has `docs/brief.json`; answer its questions, or delete it to start over | - |
| `invalid-answer` | `brief -Do answer`: the value is not one of the question's options (or, for a genre, not a gameplay term of `genres-uw.json`), or empty; a text answer is not one line of plain words or has the wrong number of parts; the `-Quote` is not a whole sentence of the description (or several in a row) word for word, contains a negation, or does not name the answer (its label or a cue); an answer without `-Quote` is for a question not among `brief.next` and not yet answered; or the question does not apply with the answers so far | `error.message` |
| `brief-incomplete` | `brief -Do gdd`: questions are still open, or answers break a rule (`brief.conflicts`) | `brief` |
| `gdd-exists` | `brief -Do gdd`: the folder already has `docs/GDD.md`; `/game` confirms and edits it | - |
| `unexpected-error` | An error the kit did not expect, such as a `-Project` folder that does not exist, a file it cannot read, or a bug in the kit | `error.message` |
| `failed` | A failure with no code of its own: no `project.godot` in the project folder, a program not found (the .NET SDK, a tool on the `PATH`), an add-on or runner set-up that is missing or misnamed, a tool that exited non-zero | `error.message` |

## Per command

**detect**: `project`, `name`, `csharp`, `solution`, `godotVersion`, `runners[]`, `goDotTestScene`,
`presets[]` (`name`, `platform`), `dotnetVersions[]` (the .NET SDKs a C# project needs: first the one its Godot runs on, `"10.0"` for
Godot 4.8 and `"8.0"` before, then the newest `netN.0` its csprojs target when it is newer, Android conditions included,
which a newer SDK also builds; an older `netN.0` adds nothing, as one SDK builds the older targets too; empty for GDScript).

**doctor**: `checks[]` (`status` OK/INFO/WARN/FAIL, `message`, `fix`), `problems`, `warnings`, `partial` (`null`, or what `-TimeoutSec`
left unchecked, as for **status** below, and also a WARN check: such a `doctor` can be `ok` and still not have looked at everything). Checks are messages, not
codes. A GDD (`docs/GDD.md`) breaking the feature grammar is a FAIL per problem, `<path> line <n>: <feature>: <problem>`
with its one `fix`: each feature has exactly one `Priority:` line (must, should, could, won't) and exactly one `Fun:` line
holding only kinds of fun, comma-separated, or `none` (at any priority); feature ids are
unique; the Steamworks, trailer, tag and privacy checks are described in [steam.md](steam.md#kit-checks) and
[store-and-legal.md](store-and-legal.md#kit-checks). `uncommittedKitFiles[]` (when the game is in a git repository)
lists the files the kit wrote that git sees as new or changed: `path` (relative to the project), `status` (`untracked` or
`modified`) and `machinePath` (the file names a drive or a home folder of this machine). With `-ReportIssue`, `issue`:
`created`, `url` (the issue created, or the open one that already has the title) and `open` (the link that files it by
hand), when no issue was created.

**build** (and `test`, `export`): `changedProjectFiles[]` (`path` from the repository root, `status` from `git status`: `M`, `??`) lists, when the game is in a git repository and the run changed or added any, the files the run changed (a mono editor adds `[dotnet]` to `project.godot` and writes `.cs.uid` files; `test-results`, `*-results`, `.godot`, `bin` and `obj` are left out; at most 50; also for `bench`, `shot`, `deck`, `soak`, `audio` and `playtest`). `importRepeated` is `true` when the import printed errors and ran once more on the imported cache before they were judged (a fresh checkout prints errors the import itself resolves; a real error is printed again and fails as `engine-errors`). `importRetried` (1 or 2) is present when Godot crashed during import and the kit retried; a crash is an exit code of 128 or more, or a negative one (a Windows crash such as -1073741819, an access violation); ordinary failures are never retried. On failure `diagnostics[]`: `file`, `line`, `column`, `code` (e.g. `CS1525`, or `NU1605` for a restore error, which has no line or column), `message`;
or `engineErrors[]`: `message`, `file` (`res://...` when Godot named one, on the line or in the `at:`/backtrace lines
under it), `line`, `key` (the error key, see the run history below).

**test**: `resultsDir`, `junitDir` (every runner's results as JUnit, `<results>/junit/<runner>-<file>.junit.xml`: JUnit
copied, TRX converted, failed `-Retry` attempts left out; for CI systems that read JUnit only; absent when no runner wrote a
report), `coverage` (`linePercent`, `minimum`, `error`: why the report could not be made, else `null`), `fixedFps` (with `-FixedFps` above 0 only: `fps`, `physicsTicksPerSecond` from
project.godot, `runners`, the selected runners it reaches (smoke, dotnet, gdunit4; empty with a warning when none runs), `warning` when the two differ, else `null`), `plantedBugs` (with `-PlantBugs`, on a passing run: [Planted bugs](#planted-bugs)), `fixedFpsHint` (only on a passing run, when `-FixedFps` would probably save time: the `dotnet` or `gdunit4` runner took over 10 s and a gdUnit4 test waits for frames or physics ticks, without `-FixedFps`, `-Coverage` or `-Filter`: `fps`, the game's tick rate, `runner`, `seconds`, `message`; a suggestion, which changes neither `ok` nor the exit code), `runnerResults[]` (`reason` says why a runner failed with no failing test: it reported no test results, or exited non-zero and recorded no failure; null otherwise, and the `tests-failed` message names it):

```json
{ "runner": "gut", "ok": false, "total": 3, "passed": 2, "failed": 1, "skipped": 0,
  "failures": [ { "name": "test/test_score.gd.test_x", "message": "[20] expected to equal [25]:", "file": "test/test_score.gd",
                  "line": 7, "details": "[20] expected to equal [25]:",
                  "problems": 1, "truncated": false, "report": null } ] }
```
The `architecture` runner's entry also has `warnings[]` (`rule`, `file`, `line`, `message`): findings that do not fail the
run. The `flows` and `validate` runners' entries have `warnings[]` with rule `engine-internal-error` when Godot's own C# bindings logged
an error (`Handle is not initialized.`) while a file was checked: `file` is the flow or file that was running (`null` outside every one),
`message` the error line; a file fails only on its own end marker or an error of its own. They have a warning with rule `exit-leak`
when Godot reported objects leaked at exit (`5 ObjectDB instances were leaked at exit`, `1 RID of type "CanvasItem" was leaked`): the leak
lines, with `file` the last flow or file that ran (any of them may have made the leak). When the runner fails on its exit code, its
failure also carries those lines, so a failed runner always names a reason. The `flows` runner warns with rule `flow-without-check` about each
flow that has no `assert`, `wait_until` or `wait_signal` step (`file` is the flow): it passes whatever the game does. The `gut` runner warns with rule `test-without-assert` about each
test that GUT ran and calls risky because it asserted nothing (`file` is the test script, `message` starts with the test's name); `passed` counts it. `pending()` skips a test, and `pass_test()` counts as an assert. gdUnit4Net and GoDotTest do not report such a test, so
their runners do not warn. A `simulation` entry of `architecture.json` that matches no script is a `nondeterministic-sim` warning on `architecture.json`, also when the rule is an `error`. A rule set to `error` in the project's `architecture.json` reports its findings as `failures` instead.
The `dotnet` and `gdunit4` runners have a warning with rule `rebuild-crash` (`file` and `line` `null`) when Godot crashed while gdUnit4Net compiled its
test scene, so its tests did not run, and the kit repeated `dotnet test` (up to twice, and not when another project of the solution had a failed test).
Any runner that starts Godot has a warning with rule `late-exit` (`file` and `line` `null`, `message` naming the cause) when its Godot
did not exit within 10 s of its done line and the kit stopped it (#471): the line each prints once it has nothing
left to do (`@@validate done N`, `@@flow done N`, `@@textsize done`, `@@layout done`, `@@placement done`, `@@glyphs done`, `@@mesh done`,
`@@style done`, GUT's `Results saved to`, GoDotTest's `Test results:`, and for `smoke`, `juice` and `playthrough` the `@@run done` that
`tools/run.gd` prints in the last frame, or its `@@run done early <frame>` as the game quits before it). Everything was printed by then: the runner is judged on
it, not failed on the exit code, and does not wait for the time limit. Something blocks the game's shutdown, such as a thread joined in
`_exit_tree`: a player quitting waits for it too. `validate`, `l10n` and `art` load the game's autoloads but do not play the game, so their
warning, and the `lateExit` of `credits`, says instead that only a run of the game (`smoke`) can tell whether a player waits. Two runs have no done line. `export -Run`: a release build ignores `-s`; it is stopped
after 300 s plus a fifth of a second per frame (`HYPERDOT_TIMEOUT`, when set, goes before that) and fails with `export-failed`. And a game with
its own `application/run/main_loop_type` that is not a GDScript class on `SceneTree` (a C# one): it holds the run until `HYPERDOT_TIMEOUT`.
The `dotnet` and `gdunit4` runners and `godottest -Coverage` need none: they do not wait for the game's shutdown (measured on 4.8 with an autoload
that never leaves the tree). When a game quits by itself before its last frame and then blocks, its exit code is lost: `smoke`, which has nothing
else to judge, fails and says so; `juice` and `playthrough` judge their log, and the warning says it.
`smoke` also fails a game that quits by itself with exit code 0 before `-Frames`, and names the frame (`The game quit by itself at frame 0, before the
120 frames of the run`): a failed start-up check looks like that. A game that ends on purpose, such as a bot's run, prints a line that starts with
`[Run] quit by design` before it quits, and passes; the log then says at which frame. `juice` and `playthrough` need no such line. A game whose own
main loop has no done line (above) cannot be checked this way.
The `juice` runner has one case named `run` (Godot's exit and engine errors) and one per rule and feedback, named
`<event> -> <feedback> within <ms> ms`; its log is `juice.log` in the results folder. With `runs` in `juice.json`, each run
has those cases with its name first (`boss: run`, `boss: hit -> flash within 100 ms`) and its own log, `juice-<name>.log`. The `playthrough` runner has `run` and one
case per expected line, named `reached: <text>`, failed with the last milestone reached, or `Not checked` after the first one
missing; its log is `playthrough.log`.
The `data` runner has a case `data.json` (files that cannot be read, references to tables it does not list, keys and types it
does not know, `min` or `max` on a type that is not a number, no table listed) and one
case `table <name>` per table, each listing up to 50 problems, one per line, in the runner's JUnit file, of which the failure here shows the first six (for a `"kind": "softlock"` table, a level's
soft-lock is one line with the steps into it; for a table with `"economy"`, each currency without a sink). A fact that a `"kind": "responses"` table's
criteria read but no rule remembers and its `facts` do not list is a warning (`fact-never-written`, `file` the table's
file, `line` null) in `runnerResults[].warnings`, and so is a table without rows (`table-empty`); neither fails the run.
The `textsize` runner has one case per resolution (`1280x800`), listing text whose font size is under the minimum,
subtitles under the subtitle minimum and, when integer scaling cuts the game off, that; a case `run` when Godot fails or
finds no visible text. Both `textsize` and `layout` also have a failing case named after a listed scene that is UI from its root (a
`Control` or `CanvasLayer`) and showed nothing while it had something hidden, so nothing of it was checked (#477). What else they could not see is a warning:
`screen-hidden` (a level, or a HUD that shows other things, whose text is hidden; a hidden autoload) and `screen-empty` (a listed scene with nothing to check). Findings in
the game's autoloads have `autoload <name>` for the scene. `ui-scale-runtime` says that the `autoloads`, or the scene in `file`,
changed the window's scale settings, with which `textsize` then measures (a scene's only for that scene). Text under the recommended size is a warning (`text-below-recommended`), subtitles under theirs
another (`subtitle-below-recommended`), in `runnerResults[].warnings`; its log is `textsize.log`.
The `placement` runner has one case per level scene that `placement.json` names, failed with its findings, one per line
(`<scene> <node path> (<x>, <y>, <z>) <rule>: <measured> (limit <limit>)`), and a case `run` when Godot fails, a
limit names a script or constant that does not exist, or no level has a node in any group it checks. Levels without one, or
`reach` or `zipline_max_angle` set for a group that is empty in every level, are a warning (`placement-nothing-checked`), and so are a
navmesh that the navigation map missed until the check set it again (`placement-navmesh-lost`) and a `setup_done` method that
takes arguments or returns no bool, which is not waited for (`placement-setup-unasked`), in `runnerResults[].warnings`; the summary (counts per group with the change since the last
run, exemptions, wayfinding) is `placement/placement.txt` in the results folder.
The `art` runner ([art-checks.md](art-checks.md)) has one case per rule (`palette`, `override`, `font`, `shape`, `icons`,
`import`, `filter`, `source`, `wholeScale`, `environment`, `budget`, `density`, `scale`, `material`, `albedo`, `lineup`);
a rule that did not run (no table in docs/STYLE.md, no class that asks for it, turned off, nothing to judge) is a skipped case with why, and one
whose Godot run stopped before measuring everything fails, before the art lock too. `runnerResults[].notes` says what was not checked: the skipped
tables, the files the material and albedo rules cannot read (models, binary resources) and the textures that are not PNG
(up to 20 of each; all are in `art/art-unread.json`: `materials[]`, `pixels[]`). When every rule is skipped, as with all checks turned off in `art.json`, the runner fails: it tested nothing. Its
findings are `runnerResults[].warnings` until the art lock (the plan's `beta.artlock` gate done, or without a plan
`"strict": true` in `art.json`), and from then on they fail their case. `runnerResults[].inventory` lists every colour the
scenes and resources set (`hex`, `count`, `setIn[]`: up to 20 `res://file:line`), most used first; the same is
`art/art-inventory.json` in the results folder; 3D measurements (triangles, materials, height, texel density per
model) are `art/art-meshes.json`; the project's images and materials, each with its median luminance, mean colour,
nearest palette colour, users and `assets.json` licence, are `art/art-textures.json` (`textures[]`, `materials[]`, `unread[]`; fields
in [art-checks.md](art-checks.md) section 6), not in `-Json`. A wrong `art.json` is `invalid-arguments`.
The `layout` runner has a passing case per profile that is clean, and one failing case per profile, scene and node
(`phone_portrait res://ui/menu.tscn TopBar/Pause`) whose message lists each problem as `kind: detail` (`off-screen`,
`unsafe-area`, `small-target`, and `small-control` when `layout.json` sets `minControlDp`: a TouchScreenButton or a Control
in the group `touch_control` under that size on a touch profile, `60 dp (9.5 mm, 158 px), under 75 dp`), separated by `; `;
a case `run` when Godot fails, a scene cannot be loaded, a profile is not understood, or nothing was found to check. Its
log is `layout.log`. A hidden screen fails, and warnings are given, as for `textsize`; `autoload-off-screen` is
something of an autoload that is entirely off screen, such as a toast waiting to slide in (one partly off screen fails).
The `l10n` runner has seven cases, `duplicate keys`, `untranslated`, `missing keys`, `too long`, `translation remaps`,
`localized audio` and `missing glyphs`; a failure lists up to 50 entries, one per line, in the runner's JUnit file, of which `details` here has the first six: `res://file: 'KEY' reason` for the first four
(`too long`: `'KEY' de is 14 characters, limit 10 (_max)` or `has 3 lines, limit 2 (_lines)`), `res://target (locale) does
not exist; ...` for remaps, and `res://target (locale, for res://source): reason; reason` for audio. Without ffmpeg and
ffprobe, `localized audio` is skipped (`skipped` counts it) and `runnerResults[].warnings` has one with rule `no-ffmpeg`.
A table Godot cannot read as UTF-8 (UTF-16, or Big5 and other code pages) is one `untranslated` entry, `res://file is
UTF-16: ...` or `res://file is not UTF-8 (...)`, and its rows are not checked. A CSV column or `.po` language that is plain
`zh` is a warning with rule `chinese-without-script` (`file` is the table).
`missing glyphs` runs `tools/glyphs.gd` in headless Godot (its log is `glyphs.log`): each entry is one locale and font,
`ja: res://fonts/latin.tres (default font) has no 始 U+59CB, 開 U+958B (in 'TITLE')`, up to 20 characters and 5 keys. The
fonts are the default one (the project theme's default font, else `gui/theme/custom_font`, else `Godot's default font (Open
Sans SemiBold)`) and every font of a `.tres` theme (`res://ui/theme.tres Button/font`), each with its fallbacks. Characters
that only a `SystemFont` in a font's chain could draw are a warning with rule `system-font` (`file` is the font), since they
depend on the player's OS. The same goes for characters Godot's own default font lacks (a project with no theme font):
they are a warning with rule `default-font`, since the engine draws them through the player's system fonts, and `glyphs.missing` still lists them.
A font the project chose that lacks a character fails. Fonts listed in `l10n.json`'s `glyphIgnoreFonts` are not reported. The l10n entry also has
`glyphs`:

```json
"glyphs": { "checked": 61,
  "fonts": [ { "name": "res://fonts/latin.tres", "where": "default font", "ignored": false } ],
  "missing": [ { "locale": "ja", "font": "res://fonts/latin.tres", "where": "default font", "characters": ["始", "開"],
                 "codePoints": ["U+59CB", "U+958B"], "keys": ["TITLE"] } ],
  "systemFont": [] }
```
`checked` counts the distinct characters of all translations; a `systemFont` entry is shaped like a `missing` one, plus
`systemFonts` (the SystemFont's font names).

`message` is the specific reason (a framework's bare "failed" is replaced by the assertion or the script error); `file`
and `line` come from the stack trace, Godot's backtrace (`res://...:7`, frames in `addons/` skipped) or GUT's `at line 7`;
`details` holds up to six meaningful lines, 600 characters at most. `problems` is how many things are wrong in that one failure: the bad rows of a
`data` table, the entries of an `l10n` case, the findings on a `layout` control, in a `placement` level or under an `art` or `architecture`
rule, the failed assertions of a GUT test (GUT counts a test's engine errors as one), and the different errors of a file in `validate`, a flow
or a `smoke` run (one that repeats every frame counts once). It is 1 for a gdUnit4Net or GoDotTest test, which stops at its first. `truncated` is
`true` when `message` and `details` leave some of it out, and `report` is then the file that has more (the runner's JUnit file, or `gut.log`),
else `null`. When the report itself is vague, the runner's log is searched for the test.
The same data is in `test-results/summary.json`.

`failureDelta` says what changed since the previous run, so a failure the latest change caused stands apart from one that
was already there. It compares this run with the newest earlier `test` run in the project's history that had the **same
scope**: the same runners and the same `-Filter` (a run that stopped before its tests, such as `build-failed`, is not a
baseline). A filtered run is therefore never compared with a full one, and never reports the tests it skipped as fixed.

```json
"failureDelta": { "comparedWith": "2026-10-21T09:00:00.0000000Z",
  "new": [ { "runner": "gut", "name": "test/test_score.gd.test_x" } ],
  "stillFailing": [ { "runner": "gut", "name": "test/test_score.gd.test_y", "streak": 3 } ], "fixed": [], "newlySkipped": [], "truncated": false,
  "longestStreak": 3 }
```
- `comparedWith`: the time (UTC) of the run compared with, or `null` when there is none (the first run, or the first with
  this scope). Then `new`, `stillFailing` and `fixed` are `null` too: nothing is called new without a baseline.
- `new`: failing now, not then. `stillFailing`: failing in both. `fixed`: failing then, not now. Items are `runner` and
  `name` (the test's name as in `failures[]`; the message is left out because it can hold numbers that change).
- `newlySkipped`: skipped now, not then (`null` when the earlier run did not record its skips, or either list was cut at 200).
  A test that failed then and is skipped now is here, not in `fixed`.
- A runner that failed without naming a failing test (it crashed, timed out or found no tests) counts as one failure
  named `(runner)`.
- `stillFailing[].streak`: how many `test` runs of the same scope in a row, this one included, the failure was in (2 when
  only the last run had it too). A run without it ends the streak; a run of another scope is not counted. The
  `godot-test-loop` skill stops changing code at 3. `longestStreak`: the largest of them, `1` when every failure is new,
  `0` when nothing failed, `null` without a baseline.
- Each side keeps at most 200 failures (the first 200 in ordinal order of `runner|name`); `truncated` is `true` when either
  side had more. A failure beyond the other side's cut is then in none of the lists.

Each `runnerResults[].failures[]` item also has `new`: `true` when it is in `failureDelta.new`, `false` when it is in
`stillFailing`, `null` without a baseline (or beyond a cut). The console shows the same as one line, e.g. `Since the run of
<time> with the same runners and filter: 1 new (gut: test_x), 2 still failing, 0 fixed`. The idea comes from Media
Molecule's test reports ([gdc/media-molecule-open-bug-count.md](gdc/media-molecule-open-bug-count.md)).

A runner passes only when at least one test passed. One whose tests were all skipped (`pending()`, `[Ignore]`, `Skip =`) fails with
the `reason` `every test was skipped (N), so nothing was tested`. Quarantined failures did run, so a runner with only those passes, but not one whose other tests were all skipped.
A `gut` run in which no test asserted anything fails the same way, with the `reason` `no test asserted anything (N without an assert, M skipped), so nothing was tested`.
`runnerResults[].skippedTests` names the first 20 skipped tests.

`flaky[]` and `quarantined[]` list what passed without being clean, so a green run never hides them (both are empty
arrays when there is nothing to list; `retry` is the `-Retry` value):

```json
"flaky": [ { "runner": "gut", "name": "test/test_net.gd.test_join", "message": "timed out", "failedAttempt": 1, "passedAttempt": 2 } ],
"quarantined": [ { "runner": "gut", "name": "test/test_ai.gd.test_flank", "message": "[2] expected to equal [3]",
                   "owner": "sam", "until": "2026-11-12", "reason": "fails on CI only, #41" } ]
```
- `-Retry <n>` (0 to 5, default 0): a runner that failed is run again, whole and with the same `-Filter`, up to n times,
  until an attempt passes. A test that failed in an earlier attempt but not in the last is **flaky**: the runner passes
  but the test is listed in `flaky[]`, in the runner's `flaky[]` (`name`, `message`, `failedAttempt`), in `summary.md`
  and in the history line. A runner that failed without naming a test and then passed is listed as `(runner)`. A test
  that fails in the last attempt fails the run as usual. Each runner entry has `attempts`; a failed attempt's results stay
  in `<Results>/<runner>.attempt<N>/`.
- `quarantine.json` in the project lists tests that still run but do not fail the run:
  `{ "tests": [ { "runner", "name", "owner", "until", "reason" } ] }`. `runner` is `dotnet`, `gdunit4`, `godottest` or
  `gut` (the kit's own checks cannot be quarantined); `name` is the test's name exactly as in `failures[].name`; `until`
  is a date (`2026-11-12`), included. A quarantined test that fails is moved from `failures[]` to `quarantined[]` (and
  from `failed`, so `total` is `passed + failed + skipped` plus the quarantined ones). The runner then passes only if no
  other test failed, it reported tests and it exited 0 or 1: a crash, a time-out, `(runner)`, `gdUnit4 (tests not run)`,
  `gdUnit4 (engine errors)` or any other test still fail it. After `until` the entry no longer applies and `doctor` reports a `FAIL` until the
  test is fixed or deleted and the entry removed; an entry more than 28 days away is a `WARN`.
- Flaky and quarantined tests are in neither `failures` nor `failureDelta`'s lists, and a test that failed in the
  compared run and is flaky or quarantined now is not `fixed`. The policy is Rare's for Sea of Thieves
  ([gdc/sea-of-thieves-automated-testing.md](gdc/sea-of-thieves-automated-testing.md)).

Each `build`, `test`, `export`, `bench`, `shot`, `audio`, `soak`, `credits`, `deck`, `doctor` and `calendar` run also appends one line to `.godot/hyperdot-history.jsonl` in the
project: `time` (UTC, the end), `started` (UTC), `command`, `ok`, `code`, `seconds`, and `failedRunners` for `test`. A `test` run that reached its
runners also records `scope` (`runners`, sorted, `filter`, `""` without `-Filter`, `full`, `true` only when every runner detection selects ran without
`-Filter`, `missing`, the detected runners an explicit `-Runners` left out, and `content`, `true` only for a
`-Runners content` run that left one of the game's own test runners out, which the Stop hook reads; in a game without tests of
its own nothing is left out and the line is a plain full run), `failures` (up to 200 ids
`<runner>|<test name>`, in ordinal order) and `failuresTruncated`; the next run of the same scope compares itself with them.
An `export` line also records `run` (`true` with `-Run`), `presets` (the presets it was asked for) and `launched` (the
ones whose build was launched and passed: `-Run` skips a preset this machine cannot launch); `plan`'s `export-run` gate
reads them. Trimming the file (to 2,000 lines, once it passes 2,500) keeps the lines `plan`'s gates read wherever they are: the newest
`export` line with `run` true, the newest full `test` run, the newest one that passed with `coverage`, each runner's newest run without `-Filter`, and the newest `test` run that failed before its runners.
A `test` line also records `coverage` (line coverage in percent, `null` when none was collected; `plan`'s `tests` gate reads it), `retry`, `flaky`, `quarantined` and `skipped` (ids as in `failures`, up to 200 each), `skippedCount`, `runnerSeconds` (each runner's seconds, retries included; `telemetry` reads it) and `runnerWarnings` (each runner's warning count, for runners that warned; `status`'s `runner-warnings` rules read the newest run without `-Filter` that ran that runner). A run that the plugin's Stop hook started has `by`: `"stop-hook"`; it counts like any other. Lines only gain keys; a reader
ignores the ones it does not know.
Every `test` line also has `tree`, the git tree of the working folder when the run started (tracked and untracked files, what `.gitignore` leaves in; `null` outside git): what the run tested, so an edit made while it ran is a change since. The plugin's Stop hook lets a session finish when no game file differs from the tree of a passing `full` run, whatever the file times say, and `status` reads it the same way. Every line also has `commit` (the short hash checked out, for `test` when it started, without uncommitted changes; `null` outside git) and `errorKeys`:
the distinct error keys of the run's log, passing or failing, in the order they first appear, up to 20. A key is one
Godot error line (`ERROR:`, `SCRIPT ERROR:`, ... as for `engine-errors`, known noise left out) with what changes between
runs taken out: numbers become `N` (line numbers, sizes, object ids, `@Node2D@23`), hex addresses `X`; `res://` and
`user://` paths stay, without their line number, and a line that names no path gets the first project frame under it:
`ERROR: Wave N spawned N enemies outside the arena at res://main.gd`. A Godot crash is `Program crashed with signal 11`
and a program stopped at the time limit `<program> was still running at the time limit and was stopped`. `status`
groups the history by key (`recurringErrors`), after Activision's error buckets for Call of Duty
([gdc/call-of-duty-error-keys.md](gdc/call-of-duty-error-keys.md)).
The plugin's Stop hook and the `retro` skill read it, and `telemetry` reports on it.

**export**: `exports[]`: `preset`, `platform`, `file`, `size` (below), `debug` (`true` with `-DebugBuild`, absent otherwise), `run` (with `-Run`, absent otherwise: `launched`, `true` when the build was launched and passed, and `reason`, `null` then, else why not; the presets not launched are also named in the top-level `warnings[]`, which also names a preset that packs `addons/gut`, with the `exclude_filter` line that leaves it out, and an Android preset exported unsigned, `package/signed=false`; and `warning`, `null` or that the build quit by itself almost at once, before its `-Frames`, also in `warnings[]`: the build is launched with `--frame-delay`, about 2 s of sleep over its frames, and one that ends sooner than those sleeps cannot have played them. `launched` stays `true`. A slow start can hide such a quit, but never causes the warning; a build that prints `[Run] quit by design` has none), `retried` (1 or 2, present when Godot crashed during the export, an exit code of 128 or more or a negative one, and the export was run again; the export's file is deleted first, and a crash on every run still fails with `export-failed`), and for Web presets `web` (`files`, `rawMb`, `gzipMb`: the export
folder's download size), `shaderBaker` for a preset that turns Godot's shader baker on (`shader_baker/enabled=true`) and
draws with Forward+ or Mobile, absent otherwise (`enabled`, `renderer`, `baked`, `reason`: `null` when baked, else why
not; Godot bakes only with a display, so `export` runs it with one and the game's renderer then, and without a display,
or when Godot cannot open the one set, exports headless and unbaked), and with `-Run -GpuValidation`, for a build launched on this machine, `gpuValidation` (see below; the
build then runs with a window instead of headless, and a Web build, drawn with WebGL, is not validated); with `-Run`, `webRuns[]` for Web presets: `preset`, `browser`, `ok`, `started`, `startMs`, `notice`
(Godot's message when the engine cannot start), `crossOriginIsolated`, `renderer`, `screenshot` (in `<preset>-debug`, not the
release folder), `errors[]`, `console[]` (up to 60 lines); with `-GameVersion`, `gameVersion`: `numbers` (`1.2.3`), `full` (`1.2.3-rc.1`)
and `androidVersionCode` (major\*1,000,000 + minor\*1,000 + patch, `1002003`, set as `version/code` of the Android presets
for the export only; `null` when the numbers make none, which fails with `invalid-arguments` if an Android preset is
exported). With `-GameVersion auto` also `tag` (the nearest tag matching `v[0-9]*`, `null` without one), `commits` (since
that tag, or in all without one) and `commit` (short hash), and the version is, as `git describe --tags --long` reads:

| Checkout | `numbers` | `full` |
|---|---|---|
| On the tag `v1.2.3-rc.1` | `1.2.3` | `1.2.3-rc.1` (as `-GameVersion v1.2.3-rc.1`) |
| 4 commits after `v1.2.3` | `1.2.3.4` | `1.2.3+4.gabc1234` |
| No tag, 12 commits | `0.0.0.12` | `0.0.0+12.gabc1234` |

After a tag the numbers are its major.minor.patch (missing ones 0, a fourth one replaced) and the commit count; the
Android version code leaves the count out, so builds between two tags share one: tag each build you upload to a store.

#### An export that was killed

`-GameVersion` changes `project.godot` (and `export_presets.cfg` for Android) while it exports, and puts them back at the
end. The originals are saved first in `.godot/hyperdot-export-version.json`, so when the kit is killed the next command
puts them back byte for byte and reports `interruptedExport`. It writes only over a file that is still exactly what the
export wrote (or a `project.godot` left empty by a kill inside the write). A file edited since is left alone; while it
still has the export's version line, `message` gives the line to put back. An edit made while the export runs is kept too: in
`project.godot` only the version line goes back at the end, and an edited `export_presets.cfg` is left for the next command to name. An empty `export_presets.cfg` is named too, not written. To keep the version, delete the saved file.
While an export still runs, other commands leave its files alone, and a second `export -GameVersion` of the project waits
for it, up to `HYPERDOT_TIMEOUT` (`export-busy`).

`exports[].size`, what makes the build big: `bytes` and `files` of the preset's output folder, `items[]` (each file or
folder at its top, a folder summed, such as a C# game's `data_*` folder: `name`, `bytes`, `files`; the 15 largest) and
`pack`, the Godot pack in the folder (a `.pck`, one embedded at the end of the executable, or one inside a `.zip` such as
a macOS `.app`), or `null` when there is none it can read (an Android export, whose files sit in the APK's assets): `file`
(as found, `game.x86_64 (embedded)` for an embedded one), `format` (4 for Godot 4.7.2), `engine`, `encrypted` (an
encrypted directory: nothing more is read), `files`, `bytes`, `byFolder[]` (`folder`: the first folder of each file's
source, `(root)` for files at the top; `bytes`, `files`) and `byType[]` (`type`: the source's extension, `(engine)` for
`project.binary` and the rest of `.godot/`; `bytes`, `files`), each the 15 largest. Imported and exported files count as
their sources, through their `.import` and `.remap` files: a texture's `.ctex` counts as `.png` in its folder, a compiled
`.gdc` as `.gd`.
**bench**: `bench` with `scene`, `seconds` (the measured run's length) and `warmupSeconds` (the unmeasured warm-up before it), `frames`, `fps` (`avg`, `low1`, `low01`: 1% and 0.1% lows), `frameMs` (`avg`, `p50`, `p90`, `p99`,
`max`), `over20ms`, `over33ms`, `hitches[]` (the first 50; `t` seconds into the run when the frame ended, `ms`, `pos`: where the camera was, `[x, y, z]` or `[x, y]`,
`null` without one, `pipelines`: shader pipelines Godot compiled in that frame; a hitch is a frame longer than twice the median and over 8.33 ms), `hitchCount` (all of them), `hitchThresholdMs`, `camera` (`3d`, `2d` or
`none`: the root viewport's active camera in most frames; for `2d` the place is the centre of the screen), `hotspotCell` (the grid
cell, aligned to the origin, in metres or pixels, `-HotspotCell`, default 10 in 3D and 512 in 2D; 0 without a camera), `hotspots[]` (where it is slow: the
10 cells of camera positions with the worst p99 frame time, worst first, each with `centre`, `frames`, `p99Ms`, `maxMs`; empty
when `camera` is `none`), `drawCalls` (`avg`, `max`), `primitives` (`avg`, `max`: triangles, lines and points drawn per
frame), `gpuMs` (`avg`, `max`: GPU time per frame; 0 when nothing is drawn), `textureMemoryMB` and `videoMemoryMB` (at the end), `objects` and `staticMemoryMB` (`start`, `end`), `customMonitors`
(each custom monitor the game registered: `start`, `end`, `delta`), `display` (`headless` means CPU timings only), `renderer`,
`driver`, `vsync`, `maxFps`, `resolution` (the window's; one it had instead of `-Resolution` when `sizeMatches` is `false`), `sizeMatches` (`null` without `-Resolution` or headless), `askedScene` (the file of the scene asked for), `otherSizeFrames` (how many measured frames had another size; `null` likewise), `scenes[]` (the scenes the measured frames were in: `scene`, `frames`, `seconds`; the scene asked for counts wherever the game moves it in the tree, and `scene` is `null` for more than two frames in a row without one), `sceneAtEnd` (`null` for none), `sceneReplacedAt` (seconds after the scene's first frame, warm-up included, when another scene was first current; `null` for never), `sceneWarning` (`null`, or in words what `bench-scene-replaced` says, when that does not fail the run), `label`, `budgetMs`, `maxDrawCalls` and `maxLoadMs` (0 when not set), and
`maxAllocBytesPerFrame` (-1 when not set). `allocations` is `null` unless the game registers the Performance monitor
`hyperdot/allocated_bytes` (C#: `GC.GetTotalAllocatedBytes(true)`, every thread; the performance skill's autoload also
registers `hyperdot/allocated_bytes_main`, `GC.GetAllocatedBytesForCurrentThread()` on the main thread). Both are read after
every measured frame, and the read is left out of the next frame's time as the subject counts are. It holds `bytesPerFrame`
(`avg`, `p99`, `max`), `framesAllocating` (frames that allocated any byte), `totalBytes`, `firstAllocatingSeconds` (when
into the measured run the first one did; `null` when none did), `mainBytesPerFrame`, `mainFramesAllocating` and
`mainTotalBytes` (the same on the main thread; `null` without the second monitor), `otherBytesPerFrame` and `otherFramesAllocating` (every other thread's share of each frame, the game's workers and the runtime's own threads alike; `null` without the second monitor), `otherThreadsWarning` (with `-MaxAllocBytesPerFrame` judging the main thread: a message, never a failure, when other threads allocated more than the limit in some frame and in over half the frames, the pattern of work a frame hands to workers, which the limit does not judge; else `null`), and `worstFrames[]` (up to 10, most
bytes first: `t` in seconds into the run, `bytes`, `mainBytes`). A gen-0 collection count says little here: a game that
allocates a little every frame can finish a run without one collection, then pay for them later as a hitch. `loadMs` is
the time from `load()` of the scene to its first frame drawn, and `loadBreakdownMs` splits it into `resource` (reading the
scene and what it loads), `instantiate` and `firstFrame` (adding it to the tree, which runs `_ready`, and drawing that
frame); the files were imported by the build step, so this is a load from `.godot/imported`, not from an exported `.pck`.
`warmup` is the unmeasured warm-up (#419): `frames`, `maxMs`, `p50Ms`, `hitchCount` (frames over the measured run's
hitch threshold) and `slowest[]` (up to 5, slowest first: `t` seconds into the warm-up, `ms`). `pipelines` counts the
shader pipelines Godot compiled (its `PIPELINE_COMPILATIONS_*` monitors; Forward+ and Mobile, always 0 under
Compatibility) while loading (`load`), warming up (`warmup`) and measuring (`measured`), each with `total`, `canvas`,
`mesh`, `surface`, `draw` and `specialization`; `measuredFrames` and `measuredHitches` are the measured frames that
compiled any, and those of them that were hitches: first-use hitches a player sees. `systemsMs` splits the frame by
system, each `avg`, `p99`, `max` (ms) and `samples`: `renderCpu` and `renderGpu` (the root viewport's CPU and GPU render
time, every measured frame), `physicsTick` and `navigationTick` (Godot's monitors, read once a second: the slowest tick
of that second). `gpuPasses[]` is `null` unless `-GpuProfile` (a display; refused with `-Headless`,
`invalid-arguments`): Godot's `--gpu-profile` profiles printed during the measured run, one entry per render pass,
slowest first, `pass`, `avgMs`, `maxMs` (the highest of its profiles: each is Godot's average over about a second, not
one frame), `percent` (of the passes' total) and `profiles` (how many; Godot prints about one a second and leaves out
passes near zero; the first profile after the warm-up is dropped, as it covers warm-up frames; `vp_end_<id>` is reported
as `vp_end`).
`frameHistogram[]` puts every measured frame in one of five fixed buckets, `fromMs` (exclusive) to `toMs` (inclusive):
0 to 8.33 (120 fps or better), to 16.67 (60), to 33.33 (30), to 50 (20), and over 50 (`toMs` `null`), each with `frames`
and `percent`; the frames add up to `frames`. A run capped by V-Sync jitters around its refresh interval, so at 60 Hz
some frames land just over 16.67: read the histogram of an `-Uncapped` run for headroom. `subjects[]` (empty without
`-Expect`) says whether the run measured what it was meant to, one per `-Expect <subject>=<count>[@<percent>]` in the
order given: `name` (the group, or `monitor:<name>`), `kind` (`group`: the members drawn are counted; a member counts when
it or a node under it draws something (in 3D a mesh, multimesh with instances, sprite with a texture, label with text,
emitting particles, CSG; in 2D a sprite with a texture, polygon, line, tiles, mesh, emitting particles, a Control that
paints, or a node whose script has `_draw`; lights, decals, notifiers, bodies, areas, shapes and markers do not) and is
visible in the tree, in a viewport that is shown, in the camera's view and cull mask, not fully transparent, not
shadow-only and within its visibility range (3D), or on screen, inside every `clip_contents` Control above it and not
faded to nothing (2D); occlusion culling, the engine's mesh LOD and `visibility_parent` are not seen. Headless, the
window is 64x64, so the screen is taken to be the project's viewport size (`-Resolution` instead when the project has
no stretch mode), and the current Camera2D's view is laid out at that size by a copy of the camera that is never drawn
(Godot's own placement: offset, zoom, rotation, limits, drag margins and smoothing, followed from the warm-up on); what
depends on the real window's size, such as anchored Controls, can still differ: count with a window for the exact
answer; `monitor`: the value of a Performance monitor the game
registered), `expected` (the count), `exact` (`true` for `=sweep`: the count must be met exactly), `samples`, `met`
(samples that reached the count), `count` (`min`, `avg`, `max`), `members` (`min`, `max`: nodes in the group, for
`group`) or `registered` (`false` when the game never registered the monitor while it was counted, for `monitor`),
`requiredPercent` (95 unless given), `metPercent` and `ok`. `subjectSampling`: `samples`, `intervalMs` (100: subjects are
counted about 10 times a second during the measured run), `costMs` (`avg`, `max`: the time one count took) and
`costExcluded` (`true` when that time is left out of the next frame's time: when no frame cap is set and V-Sync is off,
mailbox or cannot be set, as on Xvfb, or the run is headless; under V-Sync or a cap the wait for the next frame absorbs
it, unless a count pushes a frame past it, which `costMs` shows). The same object is written to
`bench-results/bench.json`, and a row is appended to `bench-results/bench.csv` (not when a subject was not met, or the scene or size was another); its
`allocMaxBytes`, `allocFrames` and `allocMainMaxBytes` columns are empty without the monitors, and an older file is
rewritten once with them added.

**sweep** (`bench -Sweep <name>=<v1,v2,...>`, in place of `bench`): `name`, `values[]`, `rounds` (`-Rounds`, 1 by default), `budgetMs`, `maxDrawCalls`,
`maxLoadMs`, `maxAllocBytesPerFrame`, `flagCheck` (whether the runs prove the game read the flag: `checkedBy[]`, the `-Expect` subjects given `=sweep`; `mapping`,
`value` when they must read the value itself, `index` when a value is no number and they must read its place in the list from 0, `null` with none; `warning`, `null` when there is one), and `rows[]`, one per value in the order given, each run with `--<name>=<value>` after `-GameArgs`: `value`,
`label` (`-Label` and `<name>=<value>`, as in `bench.csv`), `ok` (the run was measured), `withinLimits` (and under
`-BudgetMs`, `-MaxDrawCalls`, `-MaxLoadMs` and `-MaxAllocBytesPerFrame`), `code` and `message` (the run's own stop, e.g. `bench-over-budget`; `null`
when it passed), `p50Ms`, `p99Ms`, `maxMs`, `fpsAvg`, `low1`, `drawCallsAvg`, `loadMs`, `allocMaxBytes` (`allocations.bytesPerFrame.max`; `null` for a run with no result or no
monitor), `allocMainMaxBytes` (`allocations.mainBytesPerFrame.max`, what `-MaxAllocBytesPerFrame` judges; `null` without `hyperdot/allocated_bytes_main`) and
`result` (the run's `bench.<name>-<value>.json`, beside its `.log`). `withinLimits[]` lists the values that passed every
limit, and `lastWithinLimits` is the last value, in order, before the first that did not (`null` when the first did not).
A value over a limit does not fail the sweep; a run that could not be measured does (`bench-sweep-failed`), and so does
one that did not meet `-Expect` (its code `bench-subject-missing`). With `-Rounds N` the whole sweep runs N times, every
other round in reverse order (A B, then B A, so a machine that warms up or slows down weighs on each value alike); each
round is its own run (`bench.<name>-<value>-r<round>.json`, labelled `... round <n>` in `bench.csv`). Each row then has
`rounds[]` (`round`, `ok`, `withinLimits`, `code`, `message`, the same numbers and `result`, one per round; a single one
without `-Rounds`), its numbers are the medians of its measured rounds, `ok` and `withinLimits` hold only when they hold
in every round (`code` and `message` are the first round's that failed or crossed a limit), `result` is the first
round's that has one, `p99Range` (`min`, `max` of its rounds' p99; `null` with none measured) and `vsFirst` (`null` on
the first row): `deltaMs` and `deltaPercent` (its p99 against the first value's), `chancePercent` (how often two values
with no real difference would have every round of one slower than every round of the other: 2 in C(n+m, n) for n and m
measured rounds; 33.3 with 2 rounds each, 10 with 3, 2.9 with 4, 0.8 with 5; `null` with fewer than 2 of either) and
`withinNoise`: `true` when the two values' p99 ranges overlap, so no round settles which is faster; `false` when they do
not and `chancePercent` is at most 5 (a difference); `null` when they do not but there were too few rounds to tell
(fewer than 4 each), or with fewer than 2 measured rounds of either. Each row is compared with the first on its own: with
many values, some will look different by chance.

**deck**: `deck` with `resolution` (`1280x800`), `budgetMs` (`-BudgetMs`, 33.3 by default), `ok`, and `parts[]`, one per
part in the order run: `part` (`textsize`, `layout`, `shot`, `bench`), `ok`, `code` (`null` when it passed; `tests-failed`
for a runner with failing cases, else the code the part stopped with, such as `bench-over-budget`, `shot-text` or
`no-display`) and `message`. The runner parts add `total`, `failed`, `failures[]` (`name`, `message`, `problems`: the runner's
JUnit cases, such as `textsize.1280x800` and `layout.steam_deck res://ui/menu.tscn Quit`) and `warnings[]` (`rule`,
`file`, `message`); `shot` adds `folder` and fails with `shot-size` when the window was not 1280x800 (bars inside it, from the stretch aspect or a content scale, are only a warning; a project that starts fullscreen or maximized gets a window of that size). `bench` runs on every scene given and adds `scenes[]` (`scene`, `ok`, `code`, `message`, `p99Ms`, `fpsAvg`, `resolution`, `allocMaxBytes`, `allocMainMaxBytes`, `warning`, the run's `sceneWarning`, `gpuValidation` with `-GpuValidation`, `engineErrors[]`, and `result`, its file: `bench.json`, or `bench.<n>-<scene>.json` for several); its own `p99Ms`, `fpsAvg`, `resolution`, `allocMaxBytes` and `allocMainMaxBytes` (`null` without the monitor) are the slowest scene's, and its `code` the first failure's. `framePacing` holds `maxFps` (the project's `application/run/max_fps`, 0 for none), `displays` (the Deck's displays and their default rates: OLED 90, LCD 60) and `warnings[]`: one message per display the cap is below and does not divide, where frames alternate between two rates (never a failure). The parts' own fields sit beside it as their
commands write them: `shots[]` and `palette` from `shot`, `bench` from `bench` (the slowest scene's), `engineErrors[]` and, with
`-GpuValidation`, `gpuValidation` from the last part that set them.

**gpuValidation** (`bench`, `shot` and, per export, `exports[].gpuValidation`, with `-GpuValidation`): `driver` (`vulkan`,
`opengl3`, `d3d12`, `metal`, or `null` when nothing was drawn), `layerLoaded` (Vulkan: whether the loader loaded
`VK_LAYER_KHRONOS_validation`; `null` for other drivers, whose logs do not say), `errorCount`, `warningCount` and
`errors[]` (the first 20: `id`, the VUID or message number, or `null`; `message`, up to 600 characters). Messages matching
`HYPERDOT_IGNORE_ERRORS` are left out. The runs get Godot's `--gpu-validation` and `--accurate-breadcrumbs` (a barrier
between the GPU markers, so a device loss names the command that caused it); not `--gpu-abort`, which would stop at the
first error, and which release builds ignore. Validation makes rendering much slower: `bench` numbers from such a run
are not frame times to keep.

**shot**: `shots[]` with `scene`, `file` (absolute path of the PNG, `<name>.png` after the scene, or after its path, `a_main.png`,
when two scenes share a name), `width`, `height`, `locale` (`null` for the project's own,
else the `-Locale` entry or `pseudo`) and `text[]`: `node` (path from the scene root), `problem` (`cut off`, `off screen`,
`missing glyphs`) and `detail` (every visible label, rich text, button, field, item list and tab bar in the scene, each with the font it draws with, `LabelSettings` and
BBCode fonts included; not `Tree`s or closed popups. Of rich text filled by code the font is unknown: a glyph is missing when none of the label's fonts has it, icons aside. Item lists and tab bars are checked for glyphs and the screen's edge, not for being cut off; text that scrolls is not cut off, and inside a `ScrollContainer` the container has to be on screen. `pseudo`'s own accents are not missing, and Godot breaks BBCode tags in `pseudo`, so text with tags is checked in the other passes); with groups to hide (`-HideGroup`, default `hud`; not with `none`), also `hidden`: per group, how many
nodes were still hidden when the picture was drawn (0 for a group with none: a misspelt group shows here), and `shownAgain` when the
game showed any of them again before the picture (it sets `visible` every frame; those are in the picture, and the log warns). The
scene's own root is never hidden, and the text check (`text[]`) still sees the hidden nodes. `renderer`: `driver` (`vulkan`, `opengl3`, `d3d12` or `metal`, from Godot's own line), `method` (`Forward+`, `Mobile` (Godot prints `Forward Mobile`) or
`Compatibility`: the method that drew, not the one asked for) and `device` (as Godot names it, e.g. `Mesa - llvmpipe (LLVM
20.1.2, 256 bits)`; both `null` when the line does not name them), and
`fallbackFromVulkan` (true when the machine has no Vulkan and Godot drew with OpenGL 3 instead, as under Xvfb on a cloud runner:
its two Vulkan errors are then not engine errors, but the pictures differ from the project's renderer, so compare them only with
pictures taken the same way). With a fixed aspect ratio (`keep`), the
picture is the game area without the black bars, so it can be smaller than `-Resolution`. Each shot has `window`: `before`
and `atPicture` (the window size before its scene was added and when the picture was taken), `contentScaleBefore` and
`contentScaleAtPicture` (`content_scale_size`, the same way), all `WxH`. A shot has `movedTo` (absent otherwise) when its scene had handed over
to another one before the picture, as a boot or splash scene does: the scene in the picture, by its file, or by its root's name when it was built in code. `-Scene` that one to picture it from its start. With `-Resolution`, a shot that is not that size also has
`sizeCause`: `kind` `scene` (this scene changed the window or the content scale), `carried` (it started at a size an earlier
scene set, as every scene is taken in one Godot; the latest such change is named), `startup` (the window was already off when the first scene started: an autoload or a project setting) or
`stretch` (nothing changed the size: the stretch aspect keeps the base size), with `scene`, `what` (`window` or `content scale`),
`from` and `to` where they apply. `-ForceResolution` (needs `-Resolution`) puts that window size, a windowed mode and the project`s content scale back before each
scene, after its first frame and just before the picture. With `-Baseline <folder>`, each shot
also has `compare`: `baseline` (the earlier PNG with the same name, or `null` when there is none), `changedPercent` (pixels that
differ at quarter resolution, `null` without a baseline), `sizeChanged`, `image` (`<name>.compare.png`: before, after, and the
changes in red) and `bands` (pixels counted at full resolution by their largest channel difference, 0 to 255: `"1"` to `"15"`,
`"16-31"`, `"32-63"`, `"64-127"` and `"128+"`, non-empty ones only; absent when the size changed); `-MaxChangedPercent <n>` turns
it into a check that fails with `shot-changed`. Under a limit (that, or `shot-tolerances.json`) a shot with no baseline picture is
new, not changed: `warnings[]` (texts, absent without any) names it, and when no shot has one the run fails with `shot-no-baseline`. With
`shot-tolerances.json` in the `-Baseline` folder each compared shot also has `compare.tolerance`: `by` (`rule`,
`max-changed-percent` or `strict`), `rule` (`index`, `shot`, `method`, `device`; `null` without one), `reason`, `bands[]`
(`band`, `pixels`, `allowed`, `over`: the headroom; `other 3+` for differences no band names), `ok` and `failure`; and the
run has `shotTolerances`: `file`, `rules` (how many) and `stale[]` (rules for this renderer that match no picture in the
folder). [shot-tolerances.md](shot-tolerances.md) has the format. With `-ColorVision protan,deutan,tritan,achroma`, each shot also has `colorVision`: one absolute PNG path per kind asked
for (`<name>.protan.png`, `<name>.deutan.png`, `<name>.tritan.png`, `<name>.achroma.png`), the picture as a protanope, deuteranope or tritanope sees
it (Machado, Oliveira and Fernandes 2009, severity 1.0, in linear RGB), and for `achroma` as someone with no colour vision sees it:
each pixel a grey of the same relative luminance, so the same CIE L* (the value view of a picture). An unknown kind is `invalid-arguments`; a picture that
could not be made is `shot-failed`.
`lateExit` is `null` unless Godot ended badly after its last picture (`@@shot done`): still running 10 s later, when the kit
stopped it with its children (something blocks the game's shutdown, such as a thread joined in `_exit_tree`), or crashing on
the way out. It has `afterScene` (the scene of the last picture), `graceSec`, `stopped` (true when the kit
stopped it), `exitCode` (Godot's own, `null` when stopped) and `message`. The pictures are kept and it is a warning, not
`shot-failed` (#461). With `-Options` it is the last option's that ended badly. `bench` (`@@bench`, its result; with `-Sweep` the last late
run's, with `run` naming it; also in `deck`), `audio -Mix` (`@@mix done`), `clip` (`@@run done` in its last frame; in `promo`, the last late clip's) and
`credits` (`@@notices done`) have the same `lateExit`, without `afterScene`, for a Godot the kit stopped (a crash after the done line still fails them) (#471): what the run printed or recorded is kept (ffmpeg
reads the recording Godot never closed), and it is a warning, not `bench-failed`, `audio-failed`, `clip-failed` or `engine-notices-failed`.
Every shot also has `palette` when the project's `docs/STYLE.md` has a palette (every `#RRGGBB` in the table rows under
`## Palette`): `onPalettePercent` (within `-PaletteTolerance`, CIEDE2000, of a palette colour), `blendPercent` (within it of
a mix of two palette colours that are both on screen, in sRGB or linear light: anti-aliasing, filtering, translucency),
`offPalettePercent` (off-palette colours, grouped with the colours within the tolerance of them, that cover at least 0.1%
of the picture each), `scatteredPercent` (smaller groups: noise, grain), `offPaletteColours` (how many groups count),
`distinctColours`, `colours[]` (the five largest groups: `hex`, the group's most common colour; `percent`; `counted`;
`nearest`, the closest palette colour, and `deltaE` to it; with `art.json`, also `setIn[]`, up to 10 `res://file:line`
that set a colour within the tolerance of it, from the art runner's inventory, left out when the scenes set no colour), `image` (`<name>.palette.png`, the counted pixels in magenta
over a dimmed copy, or `null` when none count) and `group` (the palette group the picture was checked against, with UI's
colours: `-Palette`, or the group `art.json`'s `"groups"` maps the scene to; `null` for none, then UI and `default` count).
The four percentages add up to 100, give or take rounding. The top-level `palette` says what was
checked: `source` (the style guide's path, or `null`), `colours[]` (every colour of the table), `groups[]` (the Group
column's groups in table order; `default` for a table without one), `toleranceDeltaE` (`-PaletteTolerance`, else `art.json`'s `"tolerance"`, else 3; `deck` too), `minColourPercent` (0.1),
`maxOffPalettePercent` (`null` without the flag) and `problem` (why there is no check, or `null`). Without
`-MaxOffPalettePercent` an off-palette share is a warning in the log; with it, `shot-off-palette`. The method and its
measurements are in [art.md](art.md#palette-check-shot).
Every shot also has `values` (#338, from the same picture pass, with or without a palette): `lightness` (CIE L*, 0 to
100) and `chroma` (C*ab; the last bin takes 90 and over), each with `bins[]` (ten bins, percent of the pixels), `median`,
`p25` and `p75`; `hue[]` (ten 36-degree bins, percent of the pixels with chroma over 5) and `chromaticPercent` (that share).
The top-level `values.groups[]` compares the screens of each palette group (the run is one group without groups;
pictures in other locales are left out): `group` (`null` for none), `screens`, and `furthest` (`null` under three
screens): `scene`, `file`, `score` (the summed distance from the group's medians of L* and chroma and their spreads,
p75 - p25) and `differences` (`lightness`, `lightnessSpread`, `chroma`, `chromaSpread`, each `screen` and `group`).
Data for the verifier; it never fails the run.
A shot of a scene whose foreground group (`art.json`'s `"foreground"`, default `hyperdot_foreground`: the characters,
pickups, what must read against the level) draws something also has `foreground` (#333; the project's own locale only).
Two more frames are taken back to back with the tree paused and temporal antialiasing and upscaling off: with and
without what the group draws (each CanvasItem's own drawing and each GeometryInstance3D; lights and occluders keep
shining, a 3D shadow goes with its mesh). The pixels that change are the foreground. `group`, `nodes` (drawing nodes
hidden), `standout` and `background` (`<name>.standout.png`, `<name>.background.png`), `foregroundPixels`,
`foregroundPercent`, `surroundPixels`, `surroundPercent` (the ring of `ring` pixels around it, 2% of the shorter side, at
least 3), `lightness` and `chroma` (each `foreground`, `surround`, their medians in whole units of CIE L* and C*ab,
rounded down, and `difference`; all `null` when there is no foreground or no surround), `deltaE` (CIEDE2000 between their
mean colours) and `readsByHueAlone` (within 10 L* of its surround: it sinks in greyscale; also a warning in the log).
What moves while paused (shaders using `TIME`, nodes that process always) and glow around the group count as
foreground; a game that reacts to pausing may show it in these frames.
Such a shot also has `silhouettes` (#418): the group's first 12 members that draw something, each drawn in its own flat
colour (an unshaded material override in 3D, Sprite3D and Label3D excepted; a flat canvas shader keeping the alpha in
2D) with shadows off, then hidden one at a time; the pixels that change are that member's. `group`, `image`
(`<name>.silhouette.png`: each member in its colour on black), `minPercent` (0.03) and `members[]`: `node` (its path
under the root), `colour`, `pixels`, `percent` (of the picture), `box` (`x`, `y`, `width`, `height`; `null` with no
pixels) and `touching` (the members whose pixels meet its own). A member with no pixels (covered or off screen), one
under `minPercent`, and each touching pair are warnings in the log; none fails the run. A 3D member drawn flat is opaque,
so alpha cut-outs (a fence, a foliage card) count as solid; glow and screen-space effects around a member count as its
pixels, as for `foreground`. A member nested under another is its own: the outer one's silhouette leaves it out.
`shot -Options` (#459) shoots several versions of one asset and checks them against each other: `-Options name=a,b,c`
runs the one `-Scene` once per value with `--name=value` added to `-GameArgs`, and `-Options scenes` runs each `-Scene` as
one option. Each option's pictures go in their own folder under `-Output`, named after the value (or the scene's path),
with the option's number in front when two values make one name (`-15` and `15`), or the number alone for a value
with no letters or digits (`+`). It cannot be combined with
`-Baseline`, `-MaxChangedPercent`, `-Locale` or `-Pseudo`, nor with a `-GameArgs` that already sets `--name`; these
are checked before setup and build. Each shot has `option` (its label: `name=value`, or the scene's file name; its path when two scenes share the file
name, and the whole value when two differ only in extension)
and `subject`: `group` (`hyperdot_subject`), `nodes`, `pixels`, `percent` (of the picture), `lightness` (the median CIE
L* of its pixels, rounded down; `null` with none), `image` (`<name>.subject.png`, with `<name>.subject-without.png` beside
it: two frames back to back, paused, with and without what the group draws, as for `foreground`) and `missing`. The
first shot of each option also has `options`: `value`, `closest` (the label of the option whose subject differs least)
and `changedPercent` (the share of the two subjects' pixels that moved by more than 25 in a channel). The top-level
`options` has `name` (`null` for `scenes`), `values[]`, `subjectGroup`, `checks` (`maxOffPalettePercent`, 5 by default
when `docs/STYLE.md` has a palette, `minOptionDifference`, `rampTolerance`, `minSubjectPercent`, `changeThreshold`),
`ramps[]` (per palette group with `ramp` rows: `group`, `shades[]` with `name`, `hex` and `lightness`, and `low` and
`high`, the allowed L*), `rows[]` (one per option: `value`, `label` (scenes that share a file name are labelled by their
path), `ok` (`false` when `problems[]` has any), `code` and `message` (its run's own failure, or `null`), `file`,
`group`, `subject`, `closest`, `changedPercent` and `problems[]`, each `code` and `message`) and `sheet`
(`<name>.options.png` under `-Output`, every option side by side and labelled; `null` unless every option passes, and a
sheet from an earlier run is deleted first). A group without a ramp, and two options whose pictures differ in size (not
compared), are warnings in the log, not failures. With several failures, the error is the first option run's
own code (`shot-expect-unmet` among them), then `shot-subject-missing`, `shot-subject-small`, `shot-options-out-of-range` and `shot-options-alike`.
With `-Expect`, every shot has `expect[]`: `monitor`, `expected`, `read` (`null` when it gave no number), `registered` and `ok`.
Every shot also has `look` ([art-checks.md](art-checks.md) section 7): `file` (`<name>.look.json`, the values in effect
when the picture was taken: the Environment that won, from the camera, a WorldEnvironment or, for a 3D view, the project
default; the camera attributes; the visible lights, a DirectionalLight3D also with `elevation` and `azimuth` in degrees
(the direction its light comes from: 0 toward -Z, 90 toward +X); the visible LightmapGI, VoxelGI and ReflectionProbe nodes (`gi`); the
sky's material (`sky`); the visible FogVolume nodes, each with its FogMaterial's values (`fogVolumes`); `project.values`, the project's light, shadow and reflection settings by the names of
[art-checks.md](art-checks.md) section 7 (`use_physical_light_units`, `contact_shadow`, `directional_soft_shadow_quality` and the rest); CanvasModulate; the uniforms of shaders on Controls covering the
window, named by the shader's file, or by the node for a shader saved inside a scene; the 3D view is the root's, or the first
SubViewport with a camera), `environment` (where the Environment came from, or `null`) and `checks[]`, one per Grading
row of `docs/STYLE.md` that applies to the picture's palette group (the group's rows, then `default` rows for other
settings): `setting`, `allowed`, `line`, `values[]` (`where`, `value`: enums by name in lower case, colours as `#RRGGBB`,
`#RRGGBBAA` when translucent, HDR clamped) and `ok` (`false` also when the picture has no such object). Pictures in other
locales (`-Locale`, `-Pseudo`) give only `file`, with empty `checks[]`: the look does not change with the language. The
top-level `look` has `source` (the style guide, or `null` without Grading rows), `rows`, `problems[]` (a value outside
its row, and a setting whose set of values differs between scenes of one palette group), `unrecorded[]` (rows naming a
class `shot` does not record, or a property the object does not have), `gradingProblems[]` (rows the table could not be
read from, which are not checked) and `note` (pictures from the OpenGL fallback, when there are Grading rows). The look is
reported before any other check can fail the run; its findings are warnings in the log and never fail it.

**shot -Flow <file,...>** (#464) plays `*.flow.json` files instead of loading scenes and takes a picture at each `{ "shot": "<name>" }` step:
`<name>.png` (`<name>.<locale>.png` with `-Locale`, where each flow is played again). Its `shots[]` add `flow` (the flow's file) and `name`; `scene` is
the scene the game was in, which may be one the flow's own scene changed to. The game is paused, at time scale 0, while a picture is
measured. Each flow, in each locale, starts with an empty throwaway `user://` folder; an autoload keeps its state unless it
has the reset method of `ui-flows`. Nothing is hidden unless
`-HideGroup` is given. A flow that passes without a `shot` step gives one picture at its end, named by the flow's path: `test-flows-options.end.png`. `-Scene`, `-Frames`, `-Options`, anything else in
a `shot` step, a picture name used twice, and `-ForceResolution` or `-RequireResolution` with a `resize` step are `invalid-arguments`. A failed step, or a game that quits before the end, is `shot-flow-failed`, with
`engineErrors[]` when the game printed any. After a failed step the last of `shots[]` is the screen at that moment, `test-flows-options.failed.png`, with `failed: true`; there
is none when the game quit or its scene was gone.

**audio**: `audio` with `targetLufs`, `toleranceLu` (2), `truePeakMaxDbtp` (-1), `files[]` (`file`, `category`: music, voice,
ambience, ui or sfx from the folder or file name; `seconds`, `integratedLufs`, `truePeakDbtp`, `rangeLu`; `integratedLufs` is
`null` for silence), `warnings[]` (`file`, `message`: a file whose true peak is over -1 dBTP, or a voice or music file more than
3 LU from its category's median; warnings never fail the run), `mix` (`null` without `-Mix`; else `file` (the recorded
`mix.wav`), `scene`, `gameArgs`, and the same four measurements), `csv`. Written to `audio-results/audio.json` and
`audio-results/loudness.csv`. Each `files[]` entry also has `onsetMs`: the start, in ms, of the first 10 ms
window whose RMS level comes within 10 dB of the file's loudest 10 ms window (0 for a sound that starts on its hit; leading
silence and a slow fade-in raise it; `null` for silence), also a column of `loudness.csv`. `onsetMaxMs` (20, `-MaxOnsetMs`) is
the bound for `sfx` and `ui` files: one that starts later adds a warning.
Each `files[]` entry also has, from the same ffmpeg run (#354; also columns of `loudness.csv`; `null` where it cannot be
measured): `sampleRate`, `channels`, `bits` (0 for Ogg Vorbis and MP3), `loop` (from the import: `none`; `wrap`, a loop
from the file's end back to its start, WAV `edit/loop_mode` 2 or 4 from sample 0, Ogg and MP3 `loop=true` from offset 0;
or `other`, ping-pong or a later loop start), `placeholder` (covered by an `assets.json` entry with `"placeholder": true`),
`shortLevelDb` (the loudest 50 ms, RMS in dBFS: the level of sounds too short for integrated loudness), `tailMs` (from the
loudest 10 ms window to the last within 60 dB of it), `startDb` and `endDb` (the first and last 10 ms window against the
loudest; -120 for digital silence), `dcOffset` (a fraction of full scale), `noiseFloorDb` (a steady floor: the quietest
fifth of the windows that are not digital silence, when they hold within 6 dB of each other and 20 dB or more under the
loudest; `null` for a sound that fades away or never gets that quiet), `rmsDb`, `centroidHz`, `flatness` and `rolloffHz`
(medians over the 2048-sample frames within 20 dB of the loudest; `null` with an ffmpeg older than 5.1, which lacks
`aspectralstats`), `phoneLossDb` (how much quieter it is through a 300 Hz high-pass, DC offset left out) and `monoLossDb`
(stereo files only: how much quieter its channels are summed to mono). Warnings, none of which fails the run, and none
for placeholders: a DC offset over 0.03; an `sfx` or `ui` file that is not a loop and ends less than 20 dB under its
loudest (cut off); an ambience file that loops end to start and whose first and last windows differ by more than 10 dB
(an audible seam); an `sfx`, `ui` or voice file that loses more than 15 dB through the high-pass (phone speakers); a file
that loses more than 6 dB in mono; and among the takes of one sound (three or more files of one category in one folder
whose names differ only by a final number or letter: `step1`..`step5`, `hit_a`..`hit_c`), a steady floor over -70 dBFS
and 15 dB above the takes' median (counting a take without one as -120), and for `sfx` and `ui` takes a tail over twice
the median and 250 ms longer (baked reverb), a spectral centroid more than 1.3 times above or below the median (brighter
or duller) and a `shortLevelDb` more than 6 dB from the median.
Every warning has a `rule` (#357): `true-peak`, `late-onset`, `loudness-spread`, `dc-offset`, `cut-end`, `loop-seam`,
`phone-speakers`, `mono-fold`, `baked-reverb`, `noise-floor`, `tone`, `take-level`, the sound-usage and mix rules below,
and the style rules `format`, `house-level`, `family-takes`, `family-spread`, `family-golden` and `music-cue`
([sound-checks.md](sound-checks.md)); sound.json's `checks` turns a rule off and its `exceptions` let files keep one.
`style`: `source` (the STYLE.md read, or `null`), `config` (whether there is a sound.json), `pillars` and `never` (the
Sound section's lines), `levels`, `families` and `cues` (rows read), `problems` (cells and keys that could not be read,
also warnings in the log and doctor checks), `strict` and `strictSource` (whether the warnings fail the run, and why).
A file's `category` comes from sound.json's `categories` globs first.
`usage` (#355): `file` (`audio-results/sound-usage.json`), `players` and `containers` (how many were found). The file
holds `players[]` (`scene`, `node`, `line`, `type`, `positional` (2D or 3D), `bus`, `stream` (`file`, a container type,
`unknown` or `null`), `files` (the sound files under it)), `containers[]` (`file`, `id` (the sub-resource, `null` for a
`.tres` of its own), `line`, `type`, `streams` (the files of each stream or clip), and `randomPitch` and
`randomVolumeOffsetDb` for a randomizer, `transitions[]` (`from`, `to` (-1 for any clip), `fromTime`: `immediate`,
`next-beat`, `next-bar` or `end`) for an interactive stream) and `files[]` (`file`, `players`, `positional`, `import`
(`normalize`, `forceMono`, `loop`, `bpm`, `beatCount`, `barBeats`, or `null` without an `.import` file)). It is read
from the scenes and resources outside `addons/` and `tests/` (an add-on's streams are followed when the game plays
them): players and streams made in code, and a player's stream set in an inherited or instanced scene's override, are
not in it. `streams` is by number: Godot leaves out a clip with no stream, which is an empty entry here. Its
warnings carry a `rule`: `import-normalize` (a WAV imported with `edit/normalize`), `positional-stereo` (a stereo file
played by a 2D or 3D player without `force/mono`), `loop-not-marked` (ambience not imported as a loop; music over 20 s
that is no loop and in no playlist or interactive stream), `interactive-timing` (a clip a NextBeat or NextBar transition
leaves from without `bpm` and `beat_count`, or a WAV), `randomizer-few` (under 3 streams), `randomizer-spread`
(`random_pitch` over 1.2 or `random_volume_offset_db` over 6) and `repeat-no-randomizer` (a player of one file whose
node or file name has a whole word footstep(s), step(s), hit(s), impact, pickup, coin, jump, land(ing), shot, shoot,
swing, punch or slash: `Island` and `white_noise` do not count).
With `-Mix` (#356) the game is started by `tools/mix.gd` (with `change_scene_to_packed`, as Godot starts it; its settings
come by environment, so the game's arguments are its own). Every frame each bus without one gets an `AudioEffectCapture`
at the end of its effects (buses the game adds, renames or loads later too), and each bus's power is measured in windows
of `mix.windowMs` (100) ms of game time, in the mix: times its fader and every fader on its way to Master at that moment,
silent while one of them is muted. A send to a later bus or to a name no bus has counts as one to Master, where Godot sends it. `mix.buses[]`:
`name`, `category` (a `source` bus's kind, from its name as for files), `role` (`master`; `return`, a bus others send
to that has a reverb, delay or similar effect or is named FX, Reverb, Room, Echo or Return; `source`, a bus named for a
kind of sound; or `other`), `volumeDb` (at the end; `null` and `gone` true for a bus the game removed), `send`, `sendFallsBack` (at the end, Godot sends it to Master instead), `effects`
(by class), `faderWhilePlayingDb` (its own fader's median over the windows it played), `activePercent` (windows within
60 dB of full scale), `medianDb` (its median level in the mix while active) and `levels` (each window's level in the mix,
`null` for silence). `mix.order[]`: `louder` and `quieter` (the source buses of each kind, joined with `+`; a bus sending
into another of its kind counts once, through that one), `louderKind`, `quieterKind`, `minDb`, `windows` (where both
played), `gapDb` (the median difference there) and `holds`, for voice over music and over ambience by 6 dB and UI over
ambience by 0 dB (game-audio, until STYLE.md's Levels table sets them, #357). `mix.scenes[]`: the scenes the recording
played in, in the order they came: `scene` (`null` while Godot had no current scene), `asked` (the one it started with), `ui` (its root is a `Control`) and `seconds`; the rule
`mix-menu` (no `-Scene`, and it never left the UI) or `mix-scene` (the `-Scene` played for less than half of it) warns, `file` the
scene, and never fails the run (#472). So does `mix-short` (`file` `mix`): the game quit by itself and under 95% of `-Seconds` was
recorded, so the figures are of that part alone (#574). Warnings with a `rule` and `file` `mix`:
`mix-order` (a pair that does not hold), `bus-not-zero` (a source bus whose fader was off 0 dB while it played) and `bus-send`
(a bus whose send Godot replaces with Master). The
players heard (polled every third frame, so a sound under about 50 ms can be missed) mark their static row in
`sound-usage.json` with `heardAs` (their path from the root), or are added with `heard: true` (players made in code); a
stereo file one of them played in 2D or 3D is a `positional-stereo` finding, and `files[]` counts them.
For `/listen` (#358) `mix` also has `matched` (`mix-matched.wav`, the recording at -23 LUFS and at most -1 dBTP by
loudnorm's two passes; `null` for a silent mix), `soundSet` (with `-SoundSet`: `folder`, `replaced` and `added`, the
project paths it replaced and the ones the game does not have; `null` without) and `baseline` (with `-Baseline`: `file`,
`windows` compared, `windowMs` and `baselineWindowMs`, `medianDiffDb`, `p95DiffDb` and `maxDiffDb` (Master's level per
window against the earlier run's; a window silent in one run only counts 99), `changedPercent` (windows more than 1 dB
apart), `loudnessDiffLu` and `same` (the same window length and count, and 95% of windows within 1 dB, or both silent:
the same play with the same sounds); `null` without; the earlier run is read before recording). The sound set's copy
leaves out `.git` and folders with a `.gdignore`, and is deleted however the run ends; the per-file results (`files`,
`sound-usage.json`) describe the project's own files, the mix the sound set. `-SoundSet` or `-Baseline` without `-Mix` is `invalid-arguments`, and so is a
sound set that replaces none of the game's files.

**sfx**: `sfx` with `outputDir`, `peakDb` (the peak every sound was scaled to), `files[]` (`path` of the WAV, `bfxr` (its
parameters, which bfxr2's editor and library open), `sound` (the preset, or the source file's name with `-Vary`), `seed`,
`seconds`, `peakDb`; the file is `<sound>-<seed>.wav`, and a seed that is not a plain file-name word gets a short stable hash appended, so different seeds never share a file; naming a sound twice makes it once), and `assetsEntry` (the `assets.json` entry for the output folder, with `"placeholder": true`, added to the project's
`assets.json` when it has one and not already there, and an existing entry for the folder gets the flag back; `null` when
the output is outside the project). The flag keeps `plan`'s `beta.placeholders` gate open and `doctor` listing the folder
until the real sounds are in and the flag is removed (#353). An unknown
`-Sound` is `invalid-arguments`, with the nearest name.

**playtest**: `playtest` with `sessionsDir`, `resultsDir`, `files` (`.json` and `.jsonl` files read), `batches`, `sessions`
(distinct session ids), `builds[]`, `events` (playtest events counted), `otherEvents` (events that are not playtest events,
such as `run_end`, ignored), `duplicates` (the same session and `seq` seen again, among the counted or among the invalid events: a batch sent twice), `invalidEvents` and
`invalid[]` (up to 20: `file`, `session`, `event`, `seq`, `reason`: an event that does not fit
`ci/godot/templates/playtest-events.json`, or the `-Schema` file, left out), `skipped[]` (`file`, `reason`: a file or `.jsonl` line that is not JSON
or not a batch; a `.jsonl` line that is one event with its `session` is a batch of one), `warnings[]` (when events did not fit: how many of how many, and the most common reason; when something was `skipped`: how much, and the first files; a level whose `bounds` hold none of an event's places), `unknownLevels[]` (levels with events that `playtest.json` does not list, when it lists any), `levels[]`
and `heatmaps[]`, `report` (the same document, `<Results>/playtest.json`) and `summary` (`<Results>/playtest.md`, a table and
the pictures). Each `levels[]` entry: `level`, `sessions` (sessions with any event in it), `levelTime` (`count`, `median`,
`min`, `max` seconds of its `level_time` events, and how many `finished`, `quit`, `failed`), `deaths` (`total`,
`medianPerSession`, `maxPerSession`), `stuck` (`total`, `sessions` with one, `medianPerSession`, `medianSeconds`,
`maxSeconds`), `revisits`, `solvedButStayed` (`total`, `medianSeconds`), `hints`, `items[]` (`item`, `sessions` that found it,
`share` of the level's sessions). Per-session medians count sessions with none as 0; a median of nothing is `null`. Each
`heatmaps[]` entry is one level and event type with positions: `level`, `event`, `file` (`<Results>/heatmaps/<level>.<event>.png`,
`-2`, `-3` after the level when an earlier level id makes the same file name, case aside),
`width`, `height`, `background` (the screenshot, or `null`), `plane` (`xy` or `xz`), `cell`, `origin` (the grid's corner), `cols`,
`rows`, `count`, `outside` (events outside `bounds`, not drawn), `maxCount` and `hotCells[]` (up to 5, most events first, then
by row and column: `col`, `row`, `count`, `from` and `to`, the cell's corners in the plane's coordinates). Only reports: no
counts fail the run.

With `-Schema <events.json>` (the game's own events, in the template's format), events are checked against that file
instead, and the report adds `schema` (its path) and `byEvent[]`, one entry per event of the schema in its order, seen or
not: `event`, `v`, `count`, `sessions` (sessions with one), `labels` (per label field: `distinct` values seen, `values[]`
(`value`, `count`, `share` of the event's count; an `allowed` list in its order, values never seen included, else the 50
most frequent) and `other` (events with a value not listed)), `flags` (per flag field: `true`, `share`), `numbers` (per number
or integer field: `count`, `median`, `min`, `max`) and `byLabel` (per label field, for the same values: `value` and
`numbers`, each number's summary among the events with that value). `levels[]` and `heatmaps[]` then come from the events
with a `level` label (heat maps: and `x`, `y` numbers, `z` optional); the per-level figures named after template events
(level time, deaths, stalls, items) count only events copied from the template unchanged. Without `-Schema` there is no
`schema` or `byEvent`.

**soak**: `soak` with `clients` (client processes), `playersPerClient` and `players` (`clients` x `-PlayersPerClient`), `seconds` (actual), `port`, `server` and `processes[]` (each: `name`, `ready`, `exitCode`,
`memoryMb` (`start`, `end`, `growthPerHour`: the steady rate, the smallest slope of the samples over the whole window and over each half, so a one-time step is not extrapolated to an hourly rate and a leak that runs the whole window is; on Linux anonymous resident memory, the heaps and stacks a leak grows, not the binary and libraries mapped from files; elsewhere the working set; `growthWholeWindowPerHour`, `growthFirstHalfPerHour`, `growthSecondHalfPerHour`: the three slopes (MB/h, rounded to 0.1) `growthPerHour` is the smallest of, over the whole window after the warm-up and over each half (with fewer than 8 samples both halves equal the whole window); `residentGrowthPerHour`: all resident memory), `cpuPercent`, `metrics` (the `[soak] metric` values the game printed),
`metricGrowth` (per metric name, in ordinal order: the values printed after the warm-up as a series, read from the log at every memory sample and dated then, so right to one sample interval: `samples`, `first`, `last`, `growthPerHour`, `growthWholeWindowPerHour`, `growthFirstHalfPerHour`, `growthSecondHalfPerHour`, per hour in the metric's own unit, rounded to 0.01, the same slopes as `memoryMb`), `unparsedMetrics[]` (the `[soak] metric` lines whose value is not a finite number, such as `1.2.3` or `inf`), `fails[]`, `log`), `clientMemoryMb` (`average`), `warnings[]` (`process`, `message`: with `-MaxGrowthMbPerHour`, a process whose `growthPerHour` is within the limit while `growthWholeWindowPerHour` or `growthSecondHalfPerHour` is over it, so a one-time step or a leak that started late; with `-MaxMetricGrowth`, a metric no process printed (`process` `null`) or one printed fewer than 3 times, so that its limit checked nothing; with `-JunkPps`, a server that does not listen for UDP, so that the flood measured nothing; never a failure, also logged in `console`), and, with `-JunkPps`, `junk` (`pps`, `packetsSent`: the loopback junk
flood's requested rate and how many packets it sent), and `stop`: how the server took SIGTERM (`signal` `SIGTERM`), or with `-StopByFile` the appearance of the
file named by its `--soak-stop-file` (`signal` `file`), at the end, after the clients were stopped (`signal`, `graceSeconds`, `exitCode` (143 when the signal killed it: no handler), `seconds` to quit,
`clean`: quit with 0 within the grace period; `null` on Windows without `-StopByFile`, as it has no SIGTERM, and when the server had already
exited). Written to `soak-results/soak.json`. Fails as `soak-failed` (a process crashed, never became ready, or printed
`[soak] fail`), `soak-leak`, `soak-metric-growth`, or, with `-RequireCleanStop`, `soak-unclean-stop`.

**credits**: `credits` with `ok`, `credits` (entries whose licence requires a visible credit), `thanks` (entries credited as a
courtesy), `notices` (licence and notice blocks in `THIRD-PARTY-NOTICES.txt`), `folder` (where the files went), `files[]`
(`CREDITS.md`, `credits.json`, `THIRD-PARTY-NOTICES.txt`), `unlisted` (how many asset files outside `addons/` no entry of `assets.json` with path, source and licence covers), `errors[]` and
`warnings[]` (`code`, `path`, `message`). Error codes: `credit-author-missing`, `credit-source-not-url`, `copyright-missing`, `licence-text-missing`,
`licence-file-missing`, `notice-file-missing`, `noderivs-modified`, `licence-blocked`, `licence-unknown`, `source-offer-missing`
(an `MPL-2.0` entry whose `source` is not a URL: players must be told where its source is),
`dotnet-notices-missing` (a path given that does not exist). Warning codes: `credit-title-missing`, `apache-notice-unchecked`,
`apache-modified`, `ofl-modified`, `mpl-modified` (changed MPL files are MPL-2.0 too), `licence-custom`, `licence-proprietary`, `engine-notices-missing`,
`asset-not-listed` (one for each of the first 50 `unlisted` files: a file `doctor` reports as having no entry),
`dotnet-notices-missing` (a C# project with no .NET runtime pack in the NuGet cache). `credits.json` has `schema`
(`game-credits/1`), `game`, `sections[]` (`id`, `heading`: a translation key, `entries[]`: `text`, `licence`, `source`)
and `noticesFile`.

**init**: `steps[]`: `status` (added/updated/skipped), `message`.

**help** (no project needed): without a name, `entries[]` (`name`, `kind`: command, skill or subagent, `summary`: one
line) and `path`, the Markdown page it wrote (`.godot/kit-help.md` of the game given by `-Project` or run in, else
`hyperdot-kit-help.md` in the temp folder); with one (`help shot`, `help /game`), `entry` with `name`, `kind`, `summary`, `page` (the rest of its text in
[help.md](help.md)), and for a skill or subagent `when` (its description), `start` (how it starts) and `file`. A name
that is both a command and the skill built on it (`calendar`) gives the command as `entry` and the skill in `also[]`. A name
help does not know, or a name given to another command, fails with `invalid-arguments`.

**flows** is a runner like the others: it appears in `runnerResults[]`; each failure's `name` is the flow file and `message` is `step N (<step>): <reason>`. A key that a step or a condition does not take, one at the top of a flow that is close to a real key or belongs in a step, a key written twice in one object, or a value it cannot use (`"wait": "sixty"`, `"seed": "abc"`), fails with the nearest key instead of being ignored. A `press` that did not press its button fails with why: hidden, disabled, outside the window, or what took the click.

**plan**: `plan` (path), `currentPhase` (`id`, `name`, `goal`, `timeboxWeeks`, `elapsedWeeks`, `timeboxDays`, `elapsedDays`; a jam plan sizes phases in days, the other plan in weeks, and both are given), `nextActions[]`
(`id`, `text`, `auto`, `check`, `optional`: an open optional gate does not hold the phase back; `detail`: for an
`export-run` gate, which presets failed or were never launched here and the command to run; for a `verdict:` gate, the
verdict found or what is missing (no file, no verdict line, or the line of a placeholder); for a `tests` or `runner:` gate, why the
suite or runner does not count as passing and the command to run; else `null` or what the check found; `tasks` and
`openTasks`: the ids of the tasks linked to the gate and of those not in `done`, which hold the gate open), `phases[]` (`id`, `name`, `complete`, `gatesDone`, `gatesTotal`), `board`
(tasks per column), `tasks[]` (`id`, `title`, `column`, `phase`, `gate` (the gate the task is evidence for, or `null`; #367), `milestone` (`M<n>` for a task `plan -Do milestones` made), `contentKind` (the kind of content of that milestone line), `addedAt`, `doneAt` (when it reached `done`; `null` elsewhere), `startCommit` (where its work began, `null` before that), `designCheck` (`verdict`, `summary`, `checkedAt`, or `null`), `feature`, `itemId`, `boardColumn`), `projectBoard` (`<owner>/<number>` or `null`),
`currentMilestone` (the milestone being built: the earliest by date in docs/MILESTONES.md with open tasks, as `id`,
`name`, `date`, `openTasks[]`; `null` when none has), `unplanned[]` (the ids of open tasks tied to no feature, gate or
milestone, and not filed in a phase after the current one),
`release` (`null` until plan.json's `release.date` is set: `date`, `daysLeft`, `businessDaysLeft`, `dateLocked`,
`deadlines` with `steamFee`, `comingSoon`, `buildReview`, `dateLock`, `firstDiscount` (30 days after release: the first day a discount other than the launch discount can start), and `storePageReview` and `demoReview` when
`release.comingSoon` and `release.nextFest` are set; all yyyy-MM-dd), `warnings[]` (release timeline warnings included;
see [plan.md](plan.md#release-dates); the launch discount and the planned discounts are checked against Steam's discount rules there too).
`plan -Do add`, `move`, `remove` and `link` also return `task` (as in `tasks[]`; for `remove`, the task removed, whose item the next sync archives; for `move` with several ids, the first); `plan -Do move` also returns `movedTasks[]` (every task moved, as in `tasks[]`); `add` and `move` to `verify` or `done` return `designCheck` (as in `status`, for these tasks, with its `warnings[]`; `null` outside git); `plan -Do sync` (experimental) returns `sync` (`board` (`<owner>/<number>`), `created` (items made), `moved` (tasks moved to follow the board), `itemsMoved` (items moved to follow the plan), `imported` (tasks added for items a person added on the board), `archived` (items of removed tasks archived), `madeProject` (whether this call made the project), `warnings`). `plan -Do size` (#370) adds `sizing`: `gdd`, `problems`, `kinds[]` (`kind`, `planned`, `built` (counted by `where`, or the
Built column; `null` when neither), `priority`, `where`, `source`, `line`), `measuredFrom` (the vertical slice's start),
`calendarDays`, `unitsBuilt`, `daysPerUnit`, `productionDaysLeft`, `must` and `all` (`units` left, `daysLow`, `daysHigh`,
`fits`: `yes`, `maybe`, `no` or `null`), `lowConfidence` (fewer than 3 units built) and `notes`. `plan -Do milestones`
adds `addedTasks[]` and `updatedTasks[]` (tasks whose milestone line changed its count; as `tasks[]`); it fails with
`invalid-arguments` when docs/MILESTONES.md is missing or not in the template's format, and while one milestone number
is used for two sections (#390). The gate check `milestones` reads docs/MILESTONES.md (its `detail` names what is
missing); a gate with `"contentCounts": true` is held while must content is short of the Content table's count.

**plan -Do check** `-Id <task or milestone>` returns `designCheck`, what the design check judges ([plan.md](plan.md#the-design-check)): `id`,
`title`, `feature`, `problem` (why there is nothing to judge: no rule, no change, no git, a shallow clone without the start; else `null`), `start` (`commit`, `source`: `doing`, `branch`,
`added`, `head` (nobody can say), `shallow` (this clone lacks the commit) or `milestone`; `unknown[]`, `guessed[]` and `shallow[]`, the tasks with `head`, with any but `doing`, `branch` and `shallow`, and with `shallow`), `tree` (the working folder as a git tree), `root` (the repository), `rules[]` (`id`, `kind`: `pillar`, `rejected`, `wont`, `out-of-scope` or
`decision`, `text`, `source` (for `git show`), `line`, `addedSince`), `recordFrom` (`start`, or `now` when there was no rule at the start), `recordChanges[]` (what the work did to
the record, as text), `files[]` (below the repository; assets and add-ons too; over 200, the deepest as their folder, ending in `/`), `diff` and `record` (the commands to use). With `-Verdict '<KEPT, BROKEN or NOT RUN>: <summary>'` and `-Checked <tree>` it
keeps the answer in `plan.json` and returns `id`, `verdict` and `summary`; a NOT RUN does not replace an earlier KEPT or BROKEN, which `stands` then names. An unknown id is `unknown-task`; another first word, no summary or one over 2000
characters, a BROKEN without a rule's id or without a `file:line`, a KEPT or BROKEN without the tree or with nothing to judge are `invalid-arguments`, and nothing is written.

**status -Handoff** `<subagent>` **-Checked** `<what>` **-Verdict** `<answer>` records one subagent handoff instead of
reporting: one line in `.godot/hyperdot-handoffs.jsonl` (`time`, `subagent`, `checked`, `verdict`, `commit`; each text on
one line, `checked` up to 500 characters, `verdict` up to 300), the newest 200 kept. It returns `handoff` (the line) and
`handoffsKept`. A name that is not lowercase letters, digits and hyphens, a missing `-Checked` or `-Verdict`, or these flags
on another command fail with `invalid-arguments`, before anything is written; so does a `godot-verifier` verdict that does not
start with `PASS`, `FAIL`, `SHOW`, `DO NOT SHOW` or `NOT RUN` (the kit could not run), as the Stop hook reads it. `.godot/` is never committed (`init` puts it
in `.gitignore`).

**status -SaveStructure** writes `plan/structure.json` beside `project.godot` instead of reporting. It returns `structureSaved` (`path`, `codeLines`, `findings`,
`functions`, `oversizedFunctions`) and `structureReplaced` (`structure`, as below, against the baseline it replaced; `null` without one). It fails with
`command-timeout` when the scan ran out of time, and with `invalid-arguments` together with `-Handoff`.

**status** (read-only; it never fails on what it finds):
- `gdd`: `path`, `draft`, `pitch`, `pillars[]` (the list items under "Pillars"), `featureCount`, `firstSession[]`, `problems[]` (the GDD grammar problems `doctor` fails
  on: `feature`, `line`, `problem`, `fix`), `supportFeatures[]` (`id`, `title`, `priority` of each must or should feature
  whose `Fun:` line is `none`: work the game needs that serves no kind of fun, listed for a design review, not a problem),
  `rejected[]` (every idea the owner turned down, for an agent to read before proposing a feature: `idea`, `date`,
  `words` (the owner's words), `line`, `feature` (`null`); first each `- yyyy-mm-dd, rejected: <the idea>: <the owner's
  words>` line (any case, no colon in the idea; outside HTML comments and code fences) under a heading that starts with
  "Changes" or "Cut list", then each `won't` feature with its title as `idea`, its id as
  `feature` and `date` and `words` `null`; a malformed rejected line is a warning here and a WARN in `doctor`, never a
  failure), or `null` when the project has no `docs/GDD.md`.
  `firstSession[]` holds the numbered steps of its "First session, step by step" section: `id` (`S1`... from the step's
  number), `text`, `tests[]` (`file`, `line` of each `GDD:S<n>` tag in tests, flows, code and `playthrough.json`) and
  `stubs[]` (the same in `*.stub.json` files, flows or a `playthrough.json` not written yet, which no runner plays). A
  confirmed GDD (not a draft) warns about steps with neither; a `GDD:S<n>` tag for a step the GDD lacks also warns.
- `features[]`: `id` (F1...), `title`, `priority`, `fun[]` (the valid kinds of fun on its `Fun:` line; empty for `Fun: none`), `doneWhen[]`, `taggedTests[]` (`file`, `line` of each `GDD:F<n>` tag in
  tests, flows, code and `playthrough.json`; stubs do not count), `tasks[]` (`id`, `column`), `testedAndPassing` (tagged tests exist, the latest full test run passed (every runner of the project, no `-Filter`), no game file changed since it started, and no test in a file with the tag was skipped, quarantined or flaky in it) and `notPassingBecause` (which of these fails, or `null`).
- `lastFullTest`: that run: `time` (when it started), `ok`, `current` (`false` when game files changed since, `null` when that could not be read in time) and `changedFiles[]` (the first 10); `null` without one. A build-only run (`-Runners none`) is not one.
- `content[]`: the GDD's Content table as `plan -Do size` gives `kinds[]` (#370).
- `plan`: `path`, `board`, `currentPhase`, `openGates[]` (`id`, `text`, `auto`, `detail`: why an automatic gate is open, or `null`, `openTasks`: the linked tasks that hold it, #367), `wipLimit`, `columns`, `tasks[]` as for `plan`, `currentMilestone` and `unplanned[]` as for `plan`; `null` without a plan, or with one `plan` would refuse as `invalid-plan` (a warning says why).
- `partial`: `null`, or, when `-TimeoutSec` (default 120) ran out before everything was read, `{ reason: "timeout", timeoutSec, skipped[], note }`: `skipped[]` holds `step` (`git activity`, `git repository`, `feature tags`, `project inventory`, `project files`, ...) and `waitingOn` (the git subcommand, the folder it was reading, or the time limit) of each step that was cut short or skipped; its fields in the result are `null` or empty. The same field is on `plan`'s and `doctor`'s results.
- `decisions[]`: `number`, `title`, `status` (Proposed, Accepted, ...), `feature`, `autoloads[]` (the autoloads its `Autoloads:` line allows), `checks[]` (its `Check:` lines) and `path` of each file in `docs/decisions/`.
  A `Check:` line of an accepted decision that names nothing (no test tagged `GDD:F<n>`, no such `.flow.json` file, an `architecture` rule
  that is unknown or not set to error, any other text but `review`) is a warning, and so are accepted decisions without one.
- `design`: what changed in the game's design record and was not shown by the Stop hook yet: `since` (what it is measured from: the last
  check, or a commit) and `changes[]` (`rule`, `file`, `line`, `removed` (`true` when the line is the one before the change), `text`), each
  also a warning; `null` for a game with neither a GDD nor decisions. The rules are in [plan.md](plan.md#the-design-record). `status` only reads; the hook keeps the
  record it last saw in `.godot/hyperdot-design.json`.
- `designCheck`: the design checks of the tasks in `verify` and of the built milestones: `rules` (how many the record has), `tasks[]` and `milestones[]`
  (`id`, `state`, `verdict`, `summary`, `checkedAt`). `state` is `none`, `no-change` (the task changed no game file), `stale` (what it judged changed since, the task was taken
  up again, or the milestone has a new task or one taken up again), `kept`, `broken` or `not-run`; all but `kept` and `no-change` (unless the task's start is a guess), and
  a milestone's `broken`, are warnings too. With no rule there is one warning that nothing can be checked, which is not a pass. `null` with no such task or milestone, no plan or no git.
- `structure`: the code's structure against `plan/structure.json` ([plan.md](plan.md#code-structure-over-time)); `null` without that file, with
  one that cannot be compared (a warning says why) or when the time ran out (`structure` in `partial`). `path`, `saved` (yyyy-MM-dd), `commit`, `worse`,
  `codeLinesThen` and `codeLinesNow`; `rules[]` (each `architecture` rule compared: `rule`, `then` and `now` (findings), `per` (`1000 code lines`, `scene` or
  `project`; `too-many-autoloads` counts the autoloads over the limit), `rateThen` and `rateNow` (`null` when there were none to divide by), `worse`, `files[]` (`file`, `then`, `now`, `lines[]`, the first 10; empty unless worse));
  `functions` (`limit`, `then` and `now` (oversized functions), `ofThen` and `ofNow` (all functions), `percentThen`, `percentNow`, `linesOverThen` and `linesOverNow` (their code lines above the limit), `worse`, `added[]` and
  `grown[]` (`file`, `line`, `name`, `then` (`null` for an added one), `now`, in code lines); `null` when not compared); `leftOut[]` (`rule` or `oversized functions`, `reason`).
  What is worse is also a warning.
- `runs`: the latest history entry per command (`test`, `build`, ...), as in `.godot/hyperdot-history.jsonl`.
- `testDuration`: `runners` (the usual scope), `runs` and `medianSeconds` (the last 10 passing test runs of that scope without
  `-Filter`), `previousRuns` and `previousMedianSeconds` (the 10 before them), `budgetSeconds` (`testBudgetSeconds` in
  `plan.json`, or `null`). Medians are `null` with no such runs. A warning when the median is over the budget, or 1.5 times
  the previous median and at least 30 s more.
- `flakyTests`: `days` (30), `testRuns` (test runs in that time) and `tests[]` (`runner`, `name`, `count`: runs in which it
  passed only on a retry, `last`), the 10 most frequent first. A test flaky in 2 or more runs is also a warning.
- `recurringErrors[]`: the error keys of the history that were in at least one failed run, the most recently seen first
  (up to 10): `key`, `count` (runs whose line has it, passing ones included), `failedRuns`, `firstSeen` and `lastSeen`
  (`time`, `commit`, `command`), `commands[]`. `count` 1 means it is new. When the latest run failed with a key first seen
  at another commit (outside git: more than a day earlier), that is a warning: the error predates the current change.
- `quarantine[]`: the entries of `quarantine.json` (`runner`, `name`, `owner`, `until`, `reason`, `expired`); an expired
  entry or a broken file is also a warning.
- `git`: `branch`, `lastCommit`, `commits7Days`, `commits28Days`, `filesChanged7Days`, `uncommitted`, `recent[]`; `null` outside git.
- `inventory`: `mainScene`, `scenes[]` (up to 60), `sceneCount`, `scriptCount`, `testFileCount`, `autoloads[]`,
  `inputActions[]`, `todoCount`, `todos[]` (`file`, `line`, `text`; up to 15).
- `placeholders`: `count` and `pastDue` (entries of `assets.json` with `"placeholder": true`, and those whose `due` date
  has passed), `entries[]` (`path`, `due` (yyyy-MM-dd or `null`), `status` (`needed` when not set), `files` (asset files the
  entry covers), `pastDue`). A placeholder past due is also a warning.
- `handoffs[]`: the 20 newest lines of the handoff log, `.godot/hyperdot-handoffs.jsonl`, newest first: `time`, `subagent`,
  `checked` (what it was asked to check), `verdict` (its answer, such as `PASS`, `FAIL: ...` or `Proposed 0003`),
  `commit` (short hash, `null` outside git). Empty without a log.
- `suggestedCommands[]`: the kit commands worth running now, from the rules in `ci/godot/workflow.json` ([workflow.md](workflow.md)): `command`,
  `args` (flags to add, such as `-Run`; empty if none), `reason` and `rule` (the rule's id). A command appears once. A rule fires when the
  command never ran, its last run failed, a file it covers is newer than that run, or the run is older than the rule's days; rules for a
  later plan phase wait for it. `test` comes with `-Runners content` when only levels, props or looks changed since the last full run passed. A rule that names a skill instead has `command` `null` and `skill` (`look`: the latest test run's art
  runner had warnings). Empty when nothing is due. Nothing is run.
- `look`: `styleGuide` (path of `docs/STYLE.md`, or `null`), `resolutions[]` (from its `Resolutions:` line), `juiceRules` (rules
  in `juice.json`, 0 without one, `null` with one the juice runner cannot use) and `juiceProblem` (what is wrong with it, or
  `null`; also a warning here and a WARN in `doctor`, never a failure).
- `warnings[]`: a draft GDD, must-have features with no tagged test, each GDD grammar problem as `GDD line <n>: <problem>.
  Fix: <fix>`, features with no plan task, tags or tasks naming
  features the GDD does not have, a failed or missing latest test run, a plan.json that cannot be read, plan overruns, repeatedly flaky tests, ended
  quarantines, placeholders past their due date, a `juice.json` the juice runner cannot use and a latest failure whose error predates the current commit.

**promo** (reads git and the GitHub API; without `-DryRun` opens one issue, creates one tag and closes the previous briefs; never
touches the game's files): `promo [-DryRun] [-GitHubOutput]`. Changes come from `Marketing:` trailers (with `Marketing-Priority: high|normal|low`,
`Marketing-Visual: yes`, and for a clip `Marketing-Scene: res://...tscn`, `Marketing-Args: --flag --other` (no comma and no bare `--`,
which cannot reach the game: no clip then), `Marketing-Seconds: 1-30`, default 5, and `Marketing-Skip: 0-30`, the scene's first seconds to leave out; a scene makes the change visual) in commit messages, and in the description of the merged pull request of a main-line commit that
has none. `-GitHubOutput` writes `clips` (the `clips[]` below, as JSON), `issue` and `green` (the commit's sha) to `$GITHUB_OUTPUT`
for the workflow's clip job. `-DryRun` on another command, or `-Promo` on any command but `init`, is `invalid-arguments`. The result is `promo`:
- `repository`, `check` (the gating check run, `<job> / Test`, its job read from `workflow`, the file that calls `godot.yml`),
  `game` (plan.json's `game`, else the project's name), `stage` (`development`, `store-page`, `demo` or `launched`, from
  plan.json's `release`), `range` (`from`: the newest `mkt/N` tag or "the last 7 days"; `firstRun`; `commits` on the main line),
  `number` (N of this brief), `dryRun`, `written` (the issue was opened and tagged).
- `green`: `null` when no main-line commit in the range passed, else `sha`, `via` (`check`, or `pull-request` when the commit
  had no run of the check and its merged pull request's head passed: then `pullRequest` and `head`).
- `shipped[]` (in the green commit or older) and `waiting[]` (newer): `text` (as written, with control characters and runs of spaces made
  one space and cut to 280 characters, a warning saying so; in the issue outside the drafts, `@` mentions
  are broken with a zero-width space; trailers inside HTML comments or fenced code are not read),
  `priority`, `visual`, `sha`, `source` (`commit` or the pull request, `#9`), `scene` (its `Marketing-Scene`, or `null`).
- `upcoming[]`: the dates of the next 28 days (today and the 27 after), by date (empty with `"calendar": false`): `date`
  (yyyy-MM-dd), `what`, `kind` (`seasonal-sale`, `next-fest` and `themed-fest` from Steam's event page, read as `calendar` reads
  it, from the `store-page` stage on; `deadline` for plan.json's release deadlines not yet done (app fee, store page review,
  Coming Soon, build review, Next Fest demo review, and the demo review of the last Next Fest before release when none is
  planned), with those missed in the last 7 days marked `(overdue)`; `release`; `discount`, the first allowed), `url`, `task`
  (the checklist line, or `null` for a date with nothing to do). Tasks: a themed fest with an opt-in page and a seasonal sale
  the game can join (`calendar`'s rule) are looked for 56 days ahead, as registration closes before the start; a Next Fest
  gets one only while the game is unreleased at its start, dated at its demo review (21 days before, 35 with
  `release.pressPreview`). A task ticked in an open brief is not asked again: the new brief keeps it ticked.
- `deadlineOnly`: nothing shipped, but an unticked date task falls within 7 days (today and the 6 after, or overdue): the brief holds the dates, the tasks and the
  changes still waiting, with no posts or drafts, its title is `Marketing dates: <game>, <day>`, and no tag is made, so next
  week's brief still covers the changes since the last one.
- `nothingShipped`: why there is no brief this week (no trailer, nothing green, or every change newer than the green commit; on a
  first run with changes waiting, that they leave the 7-day window next week unless a commit before them is tagged `mkt/0`) when
  no date is due within 7 days either; the rest below is then absent or empty, and nothing is written.
- `title`, `body` (the issue's Markdown), `carried[]` (unticked tasks of the open briefs, each ending `(from #N)`, less the ones
  this week asks for anyway), `drafts` (`source`: `template` or `ai`; `model`; `fallbackReason`: why the AI drafts were not used;
  `text`: `discord`, `bluesky`, `steam` as the channels and stage allow, Steam from `store-page` on; as they will be pasted, in
  code blocks in the issue). Carried tasks are read from the `## Tasks` section only.
- `issue` (`number`, `url`) and `tag` (`mkt/N`), `null` in a dry run and `tag` `null` in a dates-only brief; `previous[]` (`number`, `closed`).
- `clips[]`: each shipped change that names a `Marketing-Scene` (one per scene, flags, length and skip), highest priority first: `name` (the clip's folder and file name,
  `<N>-<i>-<text>`), `text`, `scene`, `gameArgs[]`, `seconds`, `skip`, `sha`. Empty when none does.
- `warnings[]`: a failed close, AI drafts not used, an unknown `Marketing-Priority`, a `Marketing-Scene` that is not a res:// scene or
  `Marketing-Seconds` out of 1 to 30 (no clip, 5 s), a `Marketing-Skip` out of 0 to 30, a plan.json that cannot be read, Steam's event
  page not read (`Coming up: ...`; the plan's deadlines are still listed).

**promo -Do clips** (after the workflow's clip job; posts one comment, never touches the game): `promo -Do clips [-Id <issue>]
[-Results clips] [-DryRun]`. Reads `<Results>/<name>/clip.json` for each clip in `HYPERDOT_CLIPS` (the brief job's `clips` output;
without it, each folder in `-Results`) and comments on brief `-Id` with what was recorded, linking `HYPERDOT_CLIPS_URL` (the artifact),
and what was not. Without `-Id`, or with `-DryRun`, the comment goes to the job summary only. An `-Id` that is not a number, or
`-Do` other than `status` and `clips`, or `-GitHubOutput` with `-Do clips`, is `invalid-arguments`. The result is `promo.clipComment`: `issue`, `posted`, `url`, `recorded[]`
(`name`, `text`, `mp4`, `gif`, `seconds`, `warnings[]`: the clip's own, which the comment lists under it), `failed[]` (`name`, `text`, `scene`), `comment`.

**palette** (writes into `-Output`, default `style/palette` in the project; no Godot): `palette` with `source` (the style
guide), `output`, `groups[]` and `files[]` (`file`, the absolute path; `status`: `written`, `unchanged`, `removed` (a
group that left the table, its file as the kit wrote it), or `edited`, a file that differs from what the kit last wrote
there, which is left alone and logged as a warning). Files: `<group>.gpl` and
`<group>.hex` per group, `palette.gd` and, in a C# project, `Palette.cs`; `.palette-files.json` remembers what the kit
wrote. A style guide without a palette fails with `no-palette`.

**clip** (records a scene; writes `<name>.mp4`, `<name>.gif`, `<name>.log` and `clip.json` in `-Output`, default `clips`; needs a display
and ffmpeg): `clip [-Scene res://...] [-Seconds 5] [-Skip 0] [-Resolution 1280x720] [-Renderer compatibility|project] [-GameArgs ...] [-Label <name>]`. Godot's Movie Maker plays the
scene at a fixed 30 fps, so a slow machine records the same clip; ffmpeg encodes an MP4 (H.264, AAC) and a 480-wide 15 fps GIF.
Movie Maker records at the project's viewport size: the MP4 is fitted into `-Resolution` when given, with bars where the shape differs
by more than 1% (`padded`), else a viewport under 720 lines is scaled up to 720, and always to even sides. Pixel art (Nearest as the project's
`default_texture_filter`) is scaled with nearest neighbour, everything else with Lanczos. On Linux it draws with OpenGL (the Compatibility
renderer), which a virtual display can run, elsewhere with the project's renderer; `-Renderer` picks one (`project` on Linux needs Vulkan: a
GPU, or Mesa's lavapipe, which is slow). `-Skip` leaves out the scene's first seconds.
`-Seconds` outside 1 to 30, `-Skip` outside 0 to 30 or more than one `-Scene` is `invalid-arguments`. The result is `clip`: `name` (`-Label`, else the scene's
file name, else `main`), `scene`, `seconds`, `skip`, `fps`, `gameArgs[]`, `mp4`, `gif`, `log`, `width`, `height` (the MP4's), `sourceWidth`, `sourceHeight`
(the recording's), `scaled`, `padded`, `renderer` (what drew it, as Godot reports it: `forward_plus`, `mobile` or `gl_compatibility`; `null` when a game with
its own main loop does not say), `projectRenderer` (what the project asks for on this platform), `content`, `warnings[]`, `mp4Bytes`, `gifBytes`. The sizes, and
`padded` with a `-Resolution`, are `null` without ffprobe. `content` is in seconds: `seconds` (the clip's real length), `blackStart` (a fade-in included), `black` (no pixel over 8%
bright), `frozenStart`, `frozen` and `frozenLongest` (identical frames for a second or more, so a loading screen with a spinner is not still). `warnings[]` holds a
renderer other than the project's, a game that ended early, a clip that starts with 0.25 s of black or 1 s of stillness, and one that is black, or stands
still in one stretch, for half its length; the document's `warnings[]` has them too, and errors the game printed while recorded. None of them fails the command.

**calendar** (reads the network or its cache, writes `calendar.ics` and the cache, never the game; it never fails on what it
finds, only with `calendar-unavailable` when no source could be read): `calendar [-Source steam,itch,epic,lootradar] [-Days 365]
[-Comparable <slug>,...] [-Offline]`. `-Source` outside the four, `-Days` outside 1 to 1095, a `-Comparable` that is not a
LootRadar slug, or any of the four flags on another command is `invalid-arguments`. The result is `calendar`:
- `today`, `until` (yyyy-MM-dd, UTC), `days`, `offline`, `ics` (path of `calendar.ics`, in `-Results`, default `calendar-results`),
  `attribution[]` (the sources used, to credit where their data is shown; LootRadar asks for "LootRadar (lootradar.gg)").
- `sources[]`: `source`, `url`, `attribution`, `ok` (it was read), `cached` (from `.godot/hyperdot-calendar`), `stale` (the
  cached copy is over 6 hours old: `-Offline`, or a failed fetch fell back to it), `fetchedAt`, `items` (events, or comparables
  read), `error` (`null`, or why it was not read or only partly).
- `events[]`, by `start`, the undated last: `source`, `kind` (`seasonal-sale`, `next-fest`, `themed-fest` and `discount-hub` from
  Steam; `jam` from itch.io; `epic-free` and `epic-discounts` from Epic), `name`, `start`, `end` (yyyy-MM-dd, inclusive),
  `tbd` (Valve lists it with no dates yet: `start` and `end` are `null`), `url`, `registration` (Valve's opt-in page, or `null`),
  `notes` (Valve's eligibility text, a jam's entrants, the games of an Epic discount window); a jam also has `joined`. Only
  events overlapping today to `until` are listed, at most 15 jams (the most joined).
- `counts`: events per kind.
- `release`: `null` without plan.json's `release.date`, else, from every event read (`-Days` narrows `events[]`, not this), `date`, `firstDiscount`, `seasonalSales[]` (each sale ending on
  or after release: `name`, `start`, `end`, `joinable` (the first day a discount may start falls before the sale's last day,
  when Valve ends it at 10 am), `partWay` (the 30 days after release end inside it), `joinFrom`),
  `firstSeasonalSale` (name, or `null`), `nextFest` (`planned`, `edition` (the edition it matches), `suggested` (the last
  edition before release whose demo deadline, 3 weeks before or 5 with `release.pressPreview`, has not passed, when none is
  planned), `demoReviewBy`), `warnings[]` (a `release.nextFest` from today on that is not an edition Valve lists, and a
  discount marked `seasonal` that falls in no seasonal sale Valve lists), `notes[]`
  (release on a sale or Next Fest day, an Epic giveaway in launch week, the plan timeline's notes).
- `timeline`: plan's release timeline (as `plan`'s `release`), or `null`.
- `comparables[]`, one per LootRadar slug read: `slug`, `title`, `url`, `steamAppId`, `genres`, `releaseDate` (LootRadar's
  text), `basePrice` (Steam's, else the highest official store's), `steamPrice`, `steamDiscountPercent`, `bestOfficialPrice`,
  `bestOfficialStore`, `officialDiscountNowPercent` (the deepest discount at an official store now), all from official stores'
  deals only; then LootRadar's own best price over every store, keyshops included, which it does not split by store:
  `lowestSeenAllStores`, `lowestSeenAllStoresDate`, `deepestDiscountAllStoresPercent` (that price against `basePrice`),
  `historyWeeks`, `historyLowAllStores`, `historyHighAllStores` (weekly, about 12 weeks); and `historySynthetic`, `historyThin`,
  `honestyScore`, `verdict`, `nextDropHintDays`, `playersNow`, `fetchedAt`. Prices as LootRadar lists them.
- `comparableSummary`: `null` without comparables, else `games`, `medianBasePrice`, `medianDeepestDiscountAllStoresPercent`,
  `medianSteamDiscountNowPercent`, `medianOfficialDiscountNowPercent`.
`warnings[]`: sources not read or read from an old copy, comparables skipped, the release timeline's and the discount rules'
warnings, and a `release.nextFest` that is not an edition Valve lists. The run is recorded in the history (for `status`'s rules)
but writes no run log.

**brief** (no Godot project needed; it writes only `docs/brief.json`, and with `-Do gdd` the draft `docs/GDD.md` and, when
there is none, `docs/STYLE.md`): `brief [-Do status|start|answer|gdd] [-TextFile <file>] [-Id <question>] [-Value <answer>]
[-Quote <sentence>] [-Project <folder>]`. The questions are `ci/godot/templates/brief-questions.json`, asked in its order;
a question with `when` applies only once the answers it names hold one of its values. The result is `brief`:
- `path` (of `docs/brief.json`), `text` (the user's description, as given to `-Do start`).
- `applicable` (questions that apply), `answeredCount`, `open`, `complete` (none open and no conflict).
- `answers[]`, only those whose question still applies: `id`, `header`, `value[]` (the option labels as the bank spells them,
  or the user's words), `source` (`text`: taken from the description with `quote`, a whole sentence of it, word for word,
  that names the answer and says no "not"; `asked`: recorded without a quote, for a question `brief` listed next or as a
  correction. The kit cannot prove the user was asked; the `/new-game` skill asks it as written).
- `next[]`: up to four open questions to ask as written: `id`, `header`, `question`, `kind` (`choice`, `multi`, `text`,
  `term`: one to `max` gameplay genres from `genres-uw.json`), `multiSelect`, `optional` (`none` is an answer), `options[]`
  (`label`, `description`), `max`.
- `stale[]`: ids answered whose question no longer applies (left out of `answers`).
- `conflicts[]`: `rule` (`fun-at-least-one`, `csharp-web`, `touch-needs-mobile`), `message`, `fix`.
`-Do gdd` also returns `written[]` (paths), `nextSteps[]` (create the Godot project when there is none, the `plan -Do init`
command with its profile, scaling a jam plan to the jam's length, `/game`), `planProfile` (`jam` or `full`), `weeklyHours`
(or `null` for a jam) and `jamLength` (or `null`). The GDD and the result use only the answers that still apply. A
`-Project` folder that does not exist is `unexpected-error`, as for every command. `-Value`,
`-Quote` and `-TextFile` on another command, a `-Do` of `plan`'s on `brief` and `brief`'s on `plan` are `invalid-arguments`.

**telemetry** (read-only; it never fails on what it finds, and writes nothing, not even a history line of its own): one view
over `.godot/hyperdot-history.jsonl`, the data the kit already keeps. `telemetry [<command>] [-Last <n>]` reads the newest
`-Last` runs (default 50, at least 1) of each command, or of the one command named (`build`, `test`, `export`, `bench`,
`shot`, `audio`, `soak`, `credits`, `deck`, `doctor` or `calendar`, the commands that leave a history line; another is `invalid-arguments`, as is
`-Last` on another command). The result is `telemetry`:
- `historyFile` (path), `last`, `command` (the one asked for, or `null`), `minRuns` (3).
- `entries`: usable lines read. `skipped`: lines dropped, a line that is not JSON or not an object with a `command`; they are
  counted, never an error. `runs`: runs in the window, all commands. A project without a history file has all three at 0,
  `commands` empty and `ok` true.
- `insufficient`: `true` when no command in the window has enough timed runs (below) to say anything about its durations;
  also when there are no runs at all.
- `commands[]`, sorted by name, one per command with a run in the window: `command`, `runs`, `passed`, `failed`, `passRate`
  (`passed` over `runs`, 0 to 1, three decimals), `timedRuns` (the passing runs with a `seconds`: a failed run stops early,
  so only passing runs are timed, as in `status`'s `testDuration`), `insufficient` (`timedRuns` below `minRuns`),
  `meanSeconds`, `medianSeconds`, `p95Seconds` (nearest rank; seconds to one decimal), `trend`, `firstRun`, `lastRun` (UTC).
  The three durations and `trend` are `null` when `insufficient`; no number is made up for a thin history. `trend` is
  `null` too below four timed runs, else `halfRuns`, `olderMeanSeconds` (the oldest `halfRuns` timed runs),
  `newerMeanSeconds` (the newest `halfRuns`; the middle run of an odd count is in neither) and `ratio` (newer over older
  mean, above 1 is slower, `null` when the older mean is 0).
- `test`: `null` without a test run in the window, else `runs` and
  - `slowestRunners[]`: `runner`, `runs` (lines that timed it), `insufficient`, `meanSeconds`, `medianSeconds`, `p95Seconds`,
    the slowest mean first, the insufficient last. Timed by the `runnerSeconds` of the history line (below), which lines
    written before it lack.
  - `hotSpots[]`: the 10 tests that failed in most runs of the window: `runner`, `name`, `failedRuns`. A test that was
    broken and fixed is a hot spot.
  - `flakyTests[]`: up to 10 tests that failed in some runs and passed in others although the code was the same, the most
    failed first: `runner`, `name`, `failedRuns` (runs that list it in `failures`), `passedRuns` (runs that ran its runner
    in full: no `-Filter`, `failures` not cut off, and did not list it as a failure, a retry or quarantined), `retryRuns`
    (runs where it passed only on a `test -Retry`), `commitsFailedAndPassed` (commits at which it both failed in one run and
    passed in another) and `basis[]`: `retry`, `same-commit`, or both. A test that failed at one commit and passed at the
    next is fixed, not flaky; outside git (no `commit`) only retries count.
- `recurringErrors[]`: as `status`'s (the same function, over the window): up to 10 error keys that were in at least one
  failed run, with `key`, `count`, `failedRuns`, `firstSeen`, `lastSeen` and `commands[]`.

### Planted bugs

`test -PlantBugs <n>` adds `plantedBugs` after a green run: whether the tests would notice a bug. In a throwaway copy it swaps one
operator, raises one whole number by 1, swaps `true` and `false` or takes one statement out, runs the unit tests, and puts it back, up to n times.

```json
"plantedBugs": { "scope": "changed", "base": "e5d43e8...", "candidates": 14, "planted": 10, "noticed": 7,
  "missed": [ { "file": "rules.gd", "line": 5, "from": "90", "to": "91", "code": "return mini(cost, 90)" } ],
  "timedOut": [], "broken": [], "leftOut": 4, "seconds": 24.9, "reason": null, "message": "Planted 10 bug(s), ..." }
```

- `missed[]`: no test failed. Look at each: a real gap gets a test; some changes make no difference to the game (a longer random
  id), so a missed bug is a warning and never fails the run. `file` is relative to the project, `code` is the line without the bug.
- A statement taken out has `to` `pass` (GDScript) or `;` (C#). Left alone: declarations, a `return` with a value, `break`, headers that open a block,
  statements over several lines and log calls. In C# only a line that is one whole call, assignment, `++`, `return;` or `continue;` counts.
- Several copies share the bugs: half the processor's cores, at most 4, and each first runs the unchanged tests itself. A copy whose unchanged tests
  fail beside the others drops out and the rest take its share. A game whose code opens a network port (`listen`, `create_server`, `TcpListener`) gets one copy.
  Tests that meet in another way, such as in one file by a fixed path, can fail each other and make a bug look noticed: set `HYPERDOT_PLANT_JOBS=1` for those.
- `timedOut[]` ran past 3 times what the run (for C# with its build) took without a bug, at least 10 s, `broken[]` did not compile: neither counts as noticed.
- `candidates` is how many places there were, `leftOut` how many of them n left untried. The same code gives the same bugs again, one per line first,
  so a new test can be checked by running it again.
- `reason` is `null` when bugs were planted. Otherwise nothing was checked, and it is `nothing-changed`, `no-candidates`,
  `no-unit-tests` (the run had no GUT tests and no plain .NET test project), `copy-does-not-run` (the tests do not run, or fail, on an unchanged copy:
  files git ignores are not in it, but for `.godot` and `addons`), `git-failed`, `project-behind-link`, `outside-root` or `failed`; `message` says more.
- `-PlantIn changed` (the default) takes the lines changed since `base`, where the branch left the default branch (`HEAD` when git knows no default branch, as in a shallow clone),
  with uncommitted lines and new files; without git, all code. Changes inside a submodule are not seen, nor scripts git ignores. `-PlantIn all` takes all code.
- GUT judges bugs in the project's GDScript, plain .NET test projects those in the C# they build. gdUnit4 and GoDotTest suites are not run, and
  `-Filter` applies. A test in quarantine, or one that needed a `-Retry`, does not count as noticing. Tests, add-ons, decimal numbers and GDScript constants outside a function are never planted in.
- The planted code runs for real: in the copy, with a home, `user://` and temp folder of its own, but with your rights. Code that deletes or sends
  things by a fixed path or address elsewhere can do so with a bug in it too. On Windows C# code still sees your own known folders (`Environment.GetFolderPath`).

## The balance report

`balance_run.gd` and `BalanceSim.Run` give one document, `schema` `hyperdot-balance/1`: `ok`, `seed`, `scenarios[]`, `groups[]`, `failed[]` and
`unclear[]`, or `error` with the code `invalid-balance`, `balance-no-rules`, `balance-rules-failed` or `invalid-arguments`. It comes from the
game's own copy of the template, not from `hyperdot.ps1`. The fields: [balance.md](balance.md).

## The add-on smoke test's document

`ci/godot/tools/Invoke-AddonSmoke.ps1 -Json` prints `schema` `hyperdot-addons-smoke-check/1`, `godot`, `ok` and `addons[]`. Each has `id`, `ref`,
`ok`, `stage` (`fetch`, `import`, `run` or `done`), `importRetries` (a crashed import is repeated), `importFaults[]` (errors the pin names),
`importErrors[]` (others, at most 5), `runErrors[]` (errors of a run that passed, at most 5: a check may have wanted them), `checks[]`, `newFaults[]`, `fixedFaults[]` (known ones that did not happen: correct the row, the pin and
the script) and `message`. Exit code 0 when every add-on passed, else 1.

## The canary's document

`ci/godot/tools/Invoke-Canary.ps1` prints one document, `schema` `godot-canary/1`, which `.github/workflows/canary.yml`
turns into its pull request, issues and step summary:

- `passing[]`, `failing[]` (`name`, `current`, `latest`, `problem`), `blocked[]` and `notes[]`: the updates tried on both
  examples, as `Update-Versions.ps1` names them (`godot`, `gut`, a NuGet package id, the tool pins).
- `addons`: `updates[]`, `review[]` and `notes[]` of `Update-AddonStatus.ps1`. `changed[]`: the files the passing
  updates rewrote (`ci/godot/godot-names.txt` too after a Godot update, refreshed from the new Godot).
- `reports`: what a passing Godot update leaves for a person, never a reason to fail it (#447); both `null` without one.
  - `versionMentions`: `findings[]` (`path`, `line`, `text`) of `tests/Test-VersionMentions.ps1`, lines that name the
    old minor as the current one, and `staleAllowances[]`; or `error`.
  - `engineClaims`: `godot`, `changed[]` (`says`, `files[]`) for each claim of `tests/Test-EngineClaims.ps1` that no
    longer holds on the new Godot, and `unquoted[]`; or `error` (the new Godot was not found, or the test printed nothing).
