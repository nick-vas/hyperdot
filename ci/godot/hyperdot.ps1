#Requires -Version 7.6
<#
.SYNOPSIS
    Build, test and export a Godot 4 project (GDScript or C#). Everything is detected from the project;
    parameters only override what was detected. Runs on Windows (locally) and Linux (GitHub runners).

.EXAMPLE
    ./ci/godot/hyperdot.ps1                        # install Godot if needed, build, run every detected test
.EXAMPLE
    ./ci/godot/hyperdot.ps1 detect                 # show what was found, change nothing
.EXAMPLE
    ./ci/godot/hyperdot.ps1 test -Runners gut -Filter test_combo
.EXAMPLE
    ./ci/godot/hyperdot.ps1 export -Preset Windows -Run    # export, then launch the build to check it starts
.EXAMPLE
    ./ci/godot/hyperdot.ps1 bench -Scene res://levels/Boss.tscn -GameArgs '--stress' -Seconds 30 -BudgetMs 16.7
.EXAMPLE
    ./ci/godot/hyperdot.ps1 bench -Sweep particles=1000,5000,20000 -BudgetMs 16.7   # one run per value: p99 against the value
.EXAMPLE
    ./ci/godot/hyperdot.ps1 bench -Sweep hair=0,16 -Rounds 5 -Expect hair=sweep   # A/B, each value 5 times: is the difference noise?
.EXAMPLE
    ./ci/godot/hyperdot.ps1 shot -Scene res://ui/Menu.tscn,res://ui/Map.tscn -Resolution 1920x1080
.EXAMPLE
    ./ci/godot/hyperdot.ps1 audio -Mix -Seconds 60 -GameArgs '--autoplay' -TargetLufs -18   # loudness of the files and of the game's mix
.EXAMPLE
    ./ci/godot/hyperdot.ps1 soak -Clients 10 -Seconds 600 -MaxGrowthMbPerHour 50   # a headless server and 10 clients for 10 minutes
.EXAMPLE
    ./ci/godot/hyperdot.ps1 sfx -Sound jump,coin,hit -Count 3 -Seed 7   # placeholder sounds in sounds/sfx: WAV and .bfxr
.EXAMPLE
    ./ci/godot/hyperdot.ps1 playtest -Sessions playtests/sessions   # per-level counts and medians, heat maps of stalls and deaths
.EXAMPLE
    ./ci/godot/hyperdot.ps1 help shot     # with a name, its page; without, a Markdown reference of everything (.godot/kit-help.md of the game)
    ./ci/godot/hyperdot.ps1 deck -Scene res://levels/Boss.tscn   # text size, layout, a screenshot and a 30 fps budget at 1280x800
#>
[CmdletBinding()]
param(
    # test (default): build, then run every test runner. build: install, addons, compile, import.
    # export: build, then export presets. setup: install Godot/.NET only. detect: print what was found.
    # doctor: check tools and project. init: wire the kit in. plan: A-to-Z game plan with gates.
    # bench: measure a scene's frame pacing. shot: save screenshots of scenes at a resolution.
    # status: GDD features, tagged tests, plan, latest runs, git activity and an inventory, in one read-only pass.
    # audio: loudness of the sound files and, with -Mix, of the game's recorded mix (needs ffmpeg).
    # soak: one headless server and -Clients headless clients of the game, run together; fails on crashes, errors and leaks.
    # credits: CREDITS.md, credits.json and THIRD-PARTY-NOTICES.txt from assets.json and the engine's notices; fails on missing credit details.
    # sfx: placeholder sound effects from a seed (bfxr's synth: coin, laser, explosion, powerup, hit, jump, blip), as WAV and .bfxr.
    # playtest: per-level counts, medians and heat maps (PNG) from a folder of playtest telemetry sessions; no Godot needed.
    # help: a Markdown reference of every command, skill and subagent (.godot/kit-help.md of the game), or the page of one (help <name>); no project needed.
    # deck: the Steam Deck check at 1280x800: textsize, layout, shot and bench with a Deck budget, one verdict.
    # brief: the structured start of a new game: the user's own description, then the questions it leaves open from a fixed bank, then a draft GDD; no Godot project needed.
    # calendar: Steam's sales and fests, itch.io jams, Epic giveaways and comparable games' prices (LootRadar), set against plan.json's release; writes calendar.ics. No Godot needed.
    # promo: the weekly marketing brief (an issue with a checklist and drafts) from the Marketing: trailers of changes in a build whose kit check passed; no Godot needed.
    # palette: docs/STYLE.md's Palette table as .gpl and .hex files per group and a Palette class (GDScript, and C# in a C# project), in -Output (style/palette); no Godot needed.
    # clip: a short recording of a scene (Godot's Movie Maker at 30 fps) as an MP4 and a GIF; needs a display and ffmpeg.
    # telemetry: one read-only view of the project's run history: per command the runs, pass rate and mean, median and p95 duration, and for test the slowest runners, failure hot spots and flaky tests; no Godot needed.
    # The sets of values (here and for -Retry, -Mcp, -Do, -Profile and others) are [ArgumentCompletions], which PowerShell does
    # not enforce while binding: Assert-KitArguments checks them in the script, so a wrong value still gives a JSON result. For
    # the same reason no parameter has a [Validate...] attribute: a number's range is a row of $KitArgumentRanges (lib/Common.ps1).
    [Parameter(Position = 0)]
    [ArgumentCompletions('test', 'build', 'export', 'setup', 'detect', 'doctor', 'init', 'plan', 'bench', 'shot', 'status', 'audio', 'soak', 'credits', 'sfx', 'playtest', 'help', 'deck', 'telemetry', 'calendar', 'brief', 'promo', 'clip', 'palette')]
    [string]$Command = 'test',
    # help: the command, skill or subagent to show the page of, e.g. help shot. telemetry: the command to report on, e.g. telemetry test.
    [Parameter(Position = 1)]
    [string]$Topic,

    # Folder with project.godot. Default: the shallowest one under the current folder.
    [string]$Project,
    # .sln/.csproj for dotnet. Default: the nearest one at or above the project.
    [string]$Solution,
    # e.g. 4.7.2 or 4.8-rc1. Default: from Godot.NET.Sdk in the csproj, else the Godot minor in project.godot config/features, else 4.8.0.
    [string]$GodotVersion,
    # validate, architecture, dotnet, gdunit4, godottest, gut, flows, smoke, juice, playthrough, l10n, data, textsize, layout, placement, art (or none to only build). Default: detected.
    [string[]]$Runners,
    # Passed to each runner's own filter.
    [string]$Filter,
    # test: run a runner that failed again, up to this many times; a test that passes on a retry passes, but is listed in
    # flaky[] and recorded in the history (status lists the repeat offenders). 0: no retries.
    [ArgumentCompletions('0', '1', '2', '3', '4', '5')]
    [int]$Retry = 0,
    # test: after a green run, plant this many bugs (at most 100), one at a time in a throwaway copy, and list those no GUT or plain
    # .NET test notices. A warning, never a failure. -PlantIn: in the lines changed since the default branch, or in all code.
    [int]$PlantBugs = 0,
    [ArgumentCompletions('changed', 'all')]
    [string]$PlantIn = 'changed',
    # status, plan: a time limit in seconds for what can wait on something outside the script (git, a GitHub call, a long folder walk).
    # status and a plain plan default to 120: when it runs out, what was gathered is printed and "partial" lists the steps that were skipped
    # and what each waited for. plan -Do sync|move|add|... has no limit unless this is given; a GitHub call that outlives it stops the command
    # with the error command-timeout. 0 turns the limit off.
    [int]$TimeoutSec = -1,
    # Collect coverage (dotnet, gdunit4, godottest, and GDScript under gut) into one report.
    [switch]$Coverage,
    # Fail when line coverage is below this percentage (implies -Coverage).
    [double]$MinCoverage = 0,
    # Presets to export. Default: every preset in export_presets.cfg.
    [string[]]$Preset,
    # export: also launch each build this machine can run (e.g. Windows builds on Windows) and fail on errors.
    [switch]$Run,
    # export: a debug build (--export-debug) in place of a release build; Android signs it with the debug keystore.
    [switch]$DebugBuild,
    # export -Run of a Web preset: the browsers to open it in (chromium, chrome, msedge, firefox, webkit), through Playwright.
    [string[]]$Browser = @('chromium'),
    # export: the game's version, e.g. a tag such as v1.2.3-rc.1. Its numbers (1.2.3) become config/version for this export
    # only (the Windows file version, macOS and Android versions); all of it becomes the C# assembly's InformationalVersion.
    # Android presets also get version/code major*1,000,000 + minor*1,000 + patch. auto: from git, the nearest v* tag and
    # the commits since it (v1.2.3 and 4 commits: 1.2.3.4, 1.2.3+4.g<commit>); needs the whole history, not a shallow clone.
    [string]$GameVersion,
    [string]$Results = 'test-results',
    [string]$Output = 'build',
    # Frames the smoke runner plays, launched exports play, and shot waits before each screenshot.
    [int]$Frames = 120,
    # test: run smoke and the Godot that gdUnit4 starts (the dotnet and gdunit4 runners) at this fixed rate of game time
    # (--fixed-fps): each frame is 1/FixedFps s of game time, as fast as the CPU allows and the same on every machine, so
    # -Frames is game time and tests that wait for physics ticks no longer wait for the wall clock. Use the game's physics
    # tick rate. Audio, the network and .NET timers still follow the wall clock. 0 (default): real time, as before.
    [int]$FixedFps = 0,
    # Your game's own flags, passed after "--" to smoke runs, export -Run, bench and shot (read them with
    # OS.GetCmdlineUserArgs()). Release exports ignore scene paths, so debug entry points belong here, e.g. '--autoplay','--seed=3'.
    [string[]]$GameArgs,
    # bench, shot, audio -Mix, clip: the scenes (res:// paths). Default: the main scene. bench, audio and clip use the first.
    [string[]]$Scene,
    # bench: seconds to measure, after -Warmup seconds that are not counted. audio -Mix: seconds to record (default 60).
    # clip: seconds to record, 1 to 30 (default 5).
    [double]$Seconds = 10,
    [double]$Warmup = 3,
    # bench: fail when the 99th-percentile frame time is above this many milliseconds (16.7 for 60 fps). 0: no budget.
    # deck: the Deck budget, 33.3 (30 fps) unless given.
    [double]$BudgetMs = 0,
    # bench: fail when the scene averages more draw calls a frame than this (bench-over-draw-calls). 0: no limit.
    [double]$MaxDrawCalls = 0,
    # bench: fail when the scene takes longer than this many milliseconds to load, from load() to its first frame drawn
    # (bench-over-load-time). 0: no limit.
    [double]$MaxLoadMs = 0,
    # bench, deck: fail when any measured frame allocates more managed bytes than this on the main thread (every thread
    # without hyperdot/allocated_bytes_main) (bench-over-allocations). -1: off; 0: no allocation at all. Needs the game to register the monitor hyperdot/allocated_bytes (C#; the performance skill).
    [double]$MaxAllocBytesPerFrame = -1,
    # bench, shot, export -Run: turn on the graphics API's validation layers (Vulkan) and fail on their errors
    # (gpu-validation-errors); a run that could not be validated (OpenGL, headless, no layer installed) fails with
    # no-gpu-validation. export -Run then launches the build with a window instead of headless.
    [switch]$GpuValidation,
    # bench: run Godot with --gpu-profile and report the GPU time of each render pass over the measured run (gpuPasses[];
    # every renderer, with a display).
    [switch]$GpuProfile,
    # bench: the size of the grid cells, in metres (3D) or pixels (2D), that frames are grouped into by camera position for
    # "hotspots", the slowest places. 0: 10 m in 3D, 512 px in 2D. playtest: the heat maps' cell (0: playtest.json's, else
    # 2 m in 3D, 64 px in 2D).
    [double]$HotspotCell = 0,
    # bench: a name for this run in bench.csv, e.g. 'vsync-off 1080p'.
    [string]$Label = '',
    # bench: one run per value, the game getting --<name>=<value> after -GameArgs, e.g. -Sweep particles=100,1000,10000; one
    # bench.csv row each (labelled "<-Label> particles=100") and a table of p99 against the value (sweep in -Json).
    [string[]]$Sweep,
    # bench -Sweep: run the whole sweep this many times, every other round in reverse order, and report each value's median
    # and whether it differs from the first value by more than the rounds vary (sweep.rows[].vsFirst.withinNoise). 1 to 20.
    [int]$Rounds = 1,
    # bench: what the run must have measured, <subject>=<count>[@<percent>]: a node group (its members drawn) or
    # monitor:<name> (a Performance monitor of the game) reaching the count in that share of samples (95% when left out);
    # the count may be "sweep", exactly the -Sweep value of each run (a monitor reads a value that is no number as its place
    # in the list, from 0). Not met: bench-subject-missing.
    # shot: monitor:<name>=<number>, what the game's monitor must read as each picture is taken, so a flag the game never
    # read fails (shot-expect-unmet); =option with -Options, each option's value or place in the list.
    [string[]]$Expect,
    # bench, shot: window size, e.g. 1920x1080.
    [string]$Resolution,
    # shot: a folder of earlier screenshots; each new one is compared with its namesake there (percent changed, side-by-side image).
    # audio -Mix: an earlier run's results (or its audio.json); the mix is compared with it window by window.
    [string]$Baseline,
    # shot -Baseline: fail (shot-changed) when a picture differs from its baseline by more than this share of pixels, or
    # changed size, and (shot-no-baseline) when no picture has a baseline. Without it, -Baseline only reports.
    [double]$MaxChangedPercent = -1,
    # shot: also take each scene in these locales (e.g. fr,ar,ja; each picture is named scene.<locale>.png) and report text
    # that is cut off, off screen or missing glyphs. -Pseudo adds a pseudolocalized pass: accented, 40% longer, in [brackets].
    [string[]]$Locale,
    [switch]$Pseudo,
    # shot: fail (shot-size) when a picture is not the size asked for with -Resolution (for example a project whose stretch aspect is keep renders at its base size); without it that is a warning.
    [switch]$RequireResolution,
    # shot: put each picture's own size in its name (main.1920x1080.png, with a locale main.fr.1920x1080.png), so the pictures of one scene at several
    # sizes sit side by side. A -Baseline taken before the names carried the size is still found under its old name.
    [switch]$NameBySize,
    # shot: hide the nodes of these groups just before each picture (default hud, the debug-tools convention), so a HUD or a
    # title overlay does not cover what is being judged; -HideGroup none keeps them. deck always keeps its HUD.
    [string[]]$HideGroup = @('hud'),
    # shot: play these flows (*.flow.json, comma-separated) instead of loading scenes, and take a picture at each of their { "shot": "<name>" }
    # steps, <name>.png: a state reached by playing, such as an open panel. A flow that stops fails the run (shot-flow-failed). Nothing is
    # hidden unless -HideGroup is given, and -Wait counts before each picture.
    [string[]]$Flow = @(),
    # shot: wait this many seconds of real time after the frames, for a title card or a fade (frames run uncapped under Xvfb).
    [double]$Wait = 0,
    # clip: leave out the scene's first seconds (0 to 30), a fade-in or a loading screen.
    [double]$Skip = 0,
    # clip: compatibility (what a virtual display draws; the default on Linux) or project (the project's renderer; the default elsewhere).
    [ArgumentCompletions('compatibility', 'project')]
    [string]$Renderer = '',
    # shot: put the requested window size and content scale back before each picture, when a scene or autoload changes them
    # (a settings autoload restoring a saved resolution); without it shot-size names the scene that changed them.
    [switch]$ForceResolution,
    # shot: also save each picture as people with colour blindness see it: protan, deutan, tritan, or achroma (no colour at all, the
    # greyscale value view) (scene.<kind>.png).
    [string[]]$ColorVision,
    # shot: every picture is checked against the palette table in docs/STYLE.md when there is one (a warning only); fail
    # (shot-off-palette) when more than this share of a picture is in colours off the palette. -PaletteTolerance: how far
    # (CIEDE2000) a colour may be from a palette colour, or from a blend of two, and still count as on it.
    [double]$MaxOffPalettePercent = -1,
    [double]$PaletteTolerance = 3,
    # shot: the palette group (a value of the Group column of STYLE.md's Palette table) every picture is checked against,
    # with UI's colours; without it, art.json's "groups" maps each scene to its group (docs/art-checks.md).
    [string]$Palette,
    # shot: options for one subject, checked against each other (#459): <name>=<v1>,<v2>,... shoots the scene once per value,
    # the game getting --<name>=<value> after -GameArgs; "scenes" shoots each -Scene as one option. The subject is the node
    # group hyperdot_subject. Fails with shot-options-alike (two options differ in under -MinOptionDifference percent of the
    # subject), shot-options-out-of-range (the subject's median L* outside its palette group's ramp, plus or minus
    # -RampTolerance), shot-subject-small (under -MinSubjectPercent of the picture) or shot-subject-missing; the sheet of
    # the options side by side (options.sheet) is written only when all pass. -MaxOffPalettePercent is 5 unless given,
    # when docs/STYLE.md has a palette.
    [string[]]$Options,
    [double]$MinOptionDifference = 3,
    [double]$RampTolerance = 10,
    [double]$MinSubjectPercent = 5,
    # soak: how many headless clients to start next to the one server.
    [int]$Clients = 4,
    # sfx: which sounds (coin, laser, explosion, powerup, hit, jump, blip; default all), how many of each from consecutive
    # seeds, and the first seed (a number or text). -Vary <file.bfxr> makes -Count variations of one sound instead,
    # each parameter moved by up to -Amount of its range. Every sound is scaled to a peak of -PeakDb dBFS.
    [string[]]$Sound,
    [int]$Count = 1,
    [string]$Seed = '1',
    [string]$Vary,
    [double]$Amount = 0.05,
    [double]$PeakDb = -6,
    # playtest: the folder of session files (telemetry batches, .json or .jsonl) to read. Default: <project>/playtests/sessions.
    [string]$Sessions,
    # playtest: the game's own event schema (as templates/playtest-events.json: events, their fields and label values) to
    # read the sessions against instead of the template; adds playtest.byEvent. A path, or one in the project (res:// too).
    [string]$Schema,
    # soak: fail when any process's memory grows faster than this many MB per hour (a leak). 0: report only.
    [double]$MaxGrowthMbPerHour = 0,
    # soak: fail when a [soak] metric the game prints grows faster than its limit per hour, as name=limit pairs, comma-separated
    # (managed_heap_after_gc_mb=5,entities=100). Each metric's growth is reported under processes[].metricGrowth either way.
    [string]$MaxMetricGrowth,
    # soak: flood the server's own port on 127.0.0.1 with this many junk UDP packets a second (loopback only), to measure
    # how the server holds up under a packet flood. 0: no flood. Reported under soak.junk; the server's input_loss_pct rises.
    [int]$JunkPps = 0,
    # soak: players each client process holds (passed as --soak-players), for games too big for one process per player; the
    # server is told clients x this (--soak-players) and the report counts players. 1: one player per process.
    [int]$PlayersPerClient = 1,
    # soak: at the end, stop the server with SIGTERM (as Docker, systemd and Kubernetes do) and wait this long for it to
    # quit; reported under soak.stop. -RequireCleanStop fails the run (soak-unclean-stop) when it does not quit with 0.
    [double]$StopGraceSeconds = 30,
    [switch]$RequireCleanStop,
    # soak: ask the server to stop with a file instead of SIGTERM, which GDScript cannot catch: the server is started with
    # --soak-stop-file=<path> and quits with 0 once that file exists. Works on Windows too.
    [switch]$StopByFile,
    # bench: V-Sync off, to see the headroom. -MaxFps caps the frame rate instead.
    [switch]$Uncapped,
    [int]$MaxFps = 0,
    # bench: run without a window. Nothing is drawn, so this measures CPU time only; it works where there is no display.
    [switch]$Headless,
    # audio: also record the game's own mix (Movie Maker, needs a display) and check it against -TargetLufs.
    [switch]$Mix,
    # audio -Mix: a folder laid out like the project whose sound files replace the game's for this recording (/listen).
    [string]$SoundSet,
    # audio -Mix: integrated loudness the mix must reach, within 2 LU. -24 for console and PC, -18 for phones and handhelds (ASWG-R001).
    [double]$TargetLufs = -24,
    # audio: warn when an sfx or ui file takes longer than this many ms to reach its level (leading silence, a slow fade-in).
    [double]$MaxOnsetMs = 20,
    # setup: also install export templates.
    [switch]$Templates,
    # detect: also write the values to $GITHUB_OUTPUT. export: also write version and android-version-code there.
    # promo: also write clips (the clips to record, JSON), issue and green there, for the workflow's clip job.
    [switch]$GitHubOutput,
    # init: also register an editor-bridge MCP server for the project.
    [ArgumentCompletions('none', 'godot-mcp', 'godot-ai')]
    [string]$Mcp = 'none',
    # init: also register minimal-godot-mcp (GDScript diagnostics and the running game's console).
    [switch]$McpDiagnostics,
    # init: folders of simulation code (below the project, or of a library beside it) in which a C# call that differs between runs or
    # machines (Random, the clock, sine, threads, hash codes) no longer builds.
    [string[]]$Simulation = @(),
    # init: also register aseprite-mcp (an agent draws pixel art in Aseprite) for this Aseprite: the program or its folder.
    [string]$McpAseprite,
    # init: also add AGENTS.md, CLAUDE.md and docs/kit-notes.md, and enable this kit as a Claude Code plugin in .claude/settings.json, which
    # supplies the skills, the subagents and the hooks. Nothing is copied into the game, so nothing goes stale there.
    [switch]$Agents,
    # init: also add .github/workflows/hyperdot-promo.yml, the weekly marketing brief (promo), and docs/promo.json, its settings. Off by default.
    [switch]$Promo,
    # init: also make gdmerge the git merge driver for scenes and resources, in .gitattributes and this clone's git settings.
    [switch]$SceneMerge,
    # init: the same as -Agents (kept for scripts written before -Agents enabled the plugin).
    [switch]$Plugin,
    # init: with -Agents, copy the skills and subagents into the game instead of enabling the plugin, for an agent host that loads no plugins.
    # Not done when the game already enables the plugin: each skill would load twice and the copy would go stale.
    [switch]$CopySkills,
    # init: where the plugin comes from. github: this kit's GitHub repository (works on any machine and in cloud sessions; update with
    # /plugin update). local: the folder this kit runs from, loaded in place (a git pull in it updates every game). Default: github.
    [ArgumentCompletions('github', 'local')]
    [string]$PluginSource = 'github',
    # plan: status (default), init (create plan/plan.json), done (mark a manual gate done: -Id), reopen (undo done: -Id), add (a task: -Title),
    # move (a task to -Column: -Id), remove (delete a task: -Id), sync (mirror the tasks to a GitHub Project: -Board), link (a task to a GDD
    # -Feature or a project -Item: -Id), check (what the design check judges for a task or milestone: -Id; with -Verdict, keeps the answer).
    # brief: status (default: the answers and the next questions), start (from -TextFile), answer (-Id, -Value, -Quote), gdd (write the draft GDD).
    # promo: status (default: the weekly brief), clips (comment on brief -Id with the clips recorded in -Results, default clips).
    [ArgumentCompletions('status', 'init', 'done', 'reopen', 'add', 'move', 'remove', 'sync', 'link', 'size', 'milestones', 'check', 'start', 'answer', 'gdd', 'clips')]
    [string]$Do = 'status',
    # plan -Do done|reopen: the gate, e.g. prototype.loop. plan -Do move|remove|link: the task id (move: several as t1,t2,t3).
    [string]$Id,
    # plan -Do add: the task title.
    [string]$Title,
    # plan -Do add|move|link: backlog, design, todo, doing, verify or done, or the board list one maps to ("To Do").
    [string]$Column,
    # plan -Do sync|link: the GitHub Project: <owner>/<number> or its URL; sync also takes just an owner (@me or a login) to make a new project
    # (the GitHub CLI must be signed in with the project scope).
    [string]$Board,
    # plan -Do init: the game's name (default: config/name).
    [string]$Game,
    # plan -Do init: full (seven phases sized in weeks) or jam (a game jam of 2 to 9 days, sized in days).
    # The flag is -Profile; the variable has another name because $PROFILE is PowerShell's own.
    [ArgumentCompletions('full', 'jam')]
    [Alias('Profile')]
    [string]$PlanProfile = 'full',
    # plan -Do add|link: the GDD feature a task delivers, e.g. F3.
    [string]$Feature,
    # plan -Do link: a task's project item id (PVTI_...).
    [string]$Item,
    # plan -Do add|link: the gate a task is evidence for, e.g. slice.feel; the task then belongs to that gate's phase and the
    # gate waits for it (#367).
    [string]$Gate,
    # plan -Do add: the phase a task belongs to, when it is not the current one (later work planned on purpose).
    [string]$Phase,
    # plan -Do done: mark a gate done although tasks linked to it are still open; the plan records the override.
    [switch]$Override,
    # status -Handoff <subagent> -Checked <what> -Verdict <answer>: record one subagent handoff in the project's handoff log
    # (.godot/hyperdot-handoffs.jsonl, the newest 200 kept) instead of reporting; status reads the log back as handoffs[].
    # plan -Do check -Id t3 -Checked <tree> -Verdict <answer>: the design check's answer, kept on the task in plan.json.
    [string]$Handoff,
    [string]$Checked,
    [string]$Verdict,
    # status: save how the code is structured now (plan/structure.json, to commit) instead of reporting: the architecture findings
    # per rule and the oversized functions. From then on status names what got worse since.
    [switch]$SaveStructure,
    # telemetry: how many of each command's newest runs to read (default 50).
    [int]$Last = 50,
    # calendar: which sources to read (steam, itch, epic, lootradar; default all), how many days ahead to list events
    # (default 365), whether to read only the cache in .godot/hyperdot-calendar, and LootRadar slugs of comparable games
    # (default plan.json's release.comparables).
    [string[]]$Source,
    [int]$Days = 365,
    [switch]$Offline,
    [string[]]$Comparable,
    # brief -Do answer: the answer (an option's label, several comma-separated, or the user's words for a text question), and,
    # when it comes from the user's description rather than a question, the sentence that states it, word for word.
    [string]$Value,
    [string]$Quote,
    # brief -Do start: a file holding the game described in the user's own words.
    [string]$TextFile,
    # promo: write the brief to the job summary (and the console) only: no issue, no tag, nothing closed.
    [switch]$DryRun,
    # doctor: when kit files are not committed in the game's repository, show the issue for the kit's repository about it and, after
    # a yes, create it with gh. Without this flag doctor only warns; it never posts anything by itself.
    [switch]$ReportIssue,
    # Print one JSON document on stdout (schema hyperdot/1) and send all logs to stderr. For agents and scripts.
    [switch]$Json,
    # Keep tool output (Godot, dotnet) off the console; it still goes to hyperdot.log in the results folder. Pair it with -Json
    # so an agent reads the verdict, with failure messages, files and lines, instead of the whole log.
    [switch]$Quiet,
    # Not a flag: whatever PowerShell could not bind to the parameters above (an unknown flag, a word too many) lands here,
    # so the script can answer it with invalid-arguments, in JSON with -Json, instead of PowerShell printing an error.
    [Parameter(ValueFromRemainingArguments = $true)]
    [object[]]$UnboundArguments
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0
foreach ($lib in 'Common', 'Setup', 'Detect', 'Report', 'Runners', 'Doctor', 'Init', 'Plan', 'Measure', 'Status', 'Architecture', 'Structure', 'Juice', 'Audio', 'SoundUsage', 'SoundStyle', 'Assets', 'Localization', 'Soak', 'Data', 'TextSize', 'Layout', 'Credits', 'Store', 'Web', 'Platforms', 'Sfx', 'Playthrough', 'Version', 'Steam', 'Context', 'Addons', 'Playtest', 'Palette', 'ShotCompare', 'BuildSize', 'Help', 'Deck', 'Placement', 'Telemetry', 'Workflow', 'WorkingTree', 'DesignGate', 'DesignCheck', 'Calendar', 'Brief', 'Promo', 'Clip', 'Art', 'Content', 'SimRules', 'GdStatements', 'GdCoverage', 'PlantedBugs') { . (Join-Path $PSScriptRoot "lib/$lib.ps1") }
Start-KitCoverage $Command
if ($Json) {
    Enable-JsonMode $Command
}
$script:QuietMode = [bool]$Quiet
# Any unexpected terminating error still ends with a structured result.
trap { Stop-GodotCi $_.Exception.Message 'unexpected-error' }
Assert-KitArguments $MyInvocation.MyCommand.ScriptBlock.Ast.ParamBlock $PSBoundParameters
Assert-KitCommandFlags $MyInvocation.MyCommand.ScriptBlock.Ast.ParamBlock $Command $PSBoundParameters
Assert-KitArgumentValues $MyInvocation.MyCommand.ScriptBlock.Ast.ParamBlock $Command $PSBoundParameters
$null = Set-DotnetRollForward

if ($PlantBugs -gt 0) { [void](Get-PlantJobs) }
if ($PSBoundParameters.ContainsKey('PlantIn') -and $PlantBugs -le 0) { Stop-GodotCi '-PlantIn says where -PlantBugs <n> plants; it needs that number' 'invalid-arguments' }

# help needs no project: it is answered before one is looked for.
$briefActions = @('status', 'start', 'answer', 'gdd')
if ($Command -eq 'brief' -and $Do -notin $briefActions) { Stop-GodotCi "brief -Do $Do is not one of: $($briefActions -join ', ')" 'invalid-arguments' }
if ($Command -eq 'promo' -and $Do -notin 'status', 'clips') { Stop-GodotCi "promo -Do $Do is not one of: status (the brief), clips (comment on it with the recorded clips)" 'invalid-arguments' }
if ($Command -eq 'promo' -and $Do -eq 'clips' -and $GitHubOutput) { Stop-GodotCi '-GitHubOutput is for the brief (promo), not promo -Do clips' 'invalid-arguments' }
if ($Command -eq 'plan' -and $Do -in 'start', 'answer', 'gdd', 'clips') { Stop-GodotCi "-Do $Do is for brief, not plan" 'invalid-arguments' }
if ($Command -eq 'help') {
    Invoke-Help $Topic $Project
    Write-JsonResult
    exit 0
}
# brief needs no Godot project either: a new game may be only a folder and an idea.
if ($Command -eq 'brief') {
    Invoke-Brief -Dir $(if ($Project) { $Project } else { $PWD.Path }) -Action $Do -Id $Id -Value $Value -Quote $Quote -TextFile $TextFile
    Write-JsonResult
    exit 0
}

$GameArgs = @(Split-GameArgs $GameArgs)
# -TimeoutSec (status, plan and doctor only) starts its limit before the project is detected, which is a slow step on a large game.
$readOnlyCommand = $Command -in 'status', 'doctor' -or ($Command -eq 'plan' -and $Do -eq 'status')
Set-CommandDeadline $(if ($TimeoutSec -ge 0) { $TimeoutSec } elseif ($readOnlyCommand) { 120 } else { 0 }) $(if ($Command -eq 'doctor') { 0.25 } else { 1 })
$info = Get-ProjectInfo -Project $Project -Solution $Solution -GodotVersion $GodotVersion -Runners $Runners -SkipRunners:($Command -eq 'export')
Move-OldKitState $info.ProjectDir
# Before anything reads the version: an export -GameVersion that was killed left its own in the project's files (#526).
if (Restore-InterruptedExport $info.ProjectDir) {
    $info = Get-ProjectInfo -Project $Project -Solution $Solution -GodotVersion $GodotVersion -Runners $Runners -SkipRunners:($Command -eq 'export')
}
$script:KitScript = $PSCommandPath
$script:KitProject = $info.ProjectDir
# A game following Valve's pattern calls SteamAPI_RestartAppIfNecessary, which (without steam_appid.txt or SteamAppId in
# the environment) relaunches through Steam and tells the game to quit: smoke runs would fail
# and export -Run would "pass" without running anything. 480 is Valve's public test app (Spacewar); a real Steam session is not needed for this to work.
if (-not $env:SteamAppId -and (Test-UsesSteam $info.ProjectDir)) {
    $env:SteamAppId = '480'
    Write-CiLog 'The game uses Steam: SteamAppId=480 for this run, so a relaunch through Steam does not end it early'
}
$presets = @(if ($Preset) { $Preset | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ } } else { $info.Presets })

# The kit's Godot stands in for a minor it has no version for: said in the log and the JSON by detect and by every command
# that sets Godot up (Invoke-Setup); doctor has a check of its own.
function Write-GodotFallback {
    if (-not $info.GodotFallback) { return }
    Set-JsonField godotFallback $info.GodotFallback
    Write-CiLog "WARNING: $($info.GodotFallback.warning)"
}

if ($Command -eq 'detect') {
    if (-not (Test-OwnGodotBin)) {
        Write-GodotFallback
        # The action passes the version found here to its other steps as -GodotVersion, so only this step can annotate the run.
        if ($GitHubOutput -and $info.GodotFallback) { Write-Console "::warning title=Godot version::$($info.GodotFallback.warning)" }
    }
    $platforms = [ordered]@{}
    foreach ($detail in (Get-ExportPresetDetails $info.ProjectDir).Values) { $platforms[$detail.Name] = $detail.Platform }
    $values = [ordered]@{
        'project'         = $info.ProjectDir
        'csharp'          = $info.IsCSharp.ToString().ToLower()
        'name'            = $info.Name
        'solution'        = $info.Solution
        'godot-version'   = $info.GodotVersion
        'runners'         = $info.Runners -join ','
        'godottest-scene' = $info.GoDotTestScene
        'presets'         = ConvertTo-Json -Depth 10 -Compress -InputObject @($presets)
        'preset-platforms' = ConvertTo-Json -Depth 10 -Compress -InputObject $platforms
        # What export -Run can launch on this machine: the action asks for a launch only of these.
        'launchable-presets' = ConvertTo-Json -Depth 5 -Compress -InputObject @($platforms.Keys | Where-Object { $platforms[$_] -eq 'Web' -or (Test-CanRunPlatform $platforms[$_]) })
        # The .NET versions to install, lowest first (8.0,10.0); empty for a GDScript project.
        'dotnet-versions' = $info.DotnetChannels -join ','
        # Presets with the shader baker on: their export needs a display (the action starts Xvfb on Linux for them).
        'baker-presets'   = ConvertTo-Json -Depth 5 -Compress -InputObject @(Get-ShaderBakerPresets $info.ProjectDir | Where-Object { $_.Enabled } | ForEach-Object { $_.Name })
    }
    if ($Json) {
        $details = Get-ExportPresetDetails $info.ProjectDir
        Set-JsonField project $info.ProjectDir
        Set-JsonField name $info.Name
        Set-JsonField csharp $info.IsCSharp
        Set-JsonField solution $info.Solution
        Set-JsonField godotVersion $info.GodotVersion
        Set-JsonField runners @($info.Runners)
        Set-JsonField goDotTestScene $info.GoDotTestScene
        Set-JsonField dotnetVersions @($info.DotnetChannels)
        Set-JsonField presets @($presets | ForEach-Object { [ordered]@{ name = $_; platform = $platforms[$_] } })
        Write-JsonResult
    } else {
        $values.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }
    }
    if ($GitHubOutput -and $env:GITHUB_OUTPUT) {
        $values.GetEnumerator() | ForEach-Object { Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "$($_.Key)=$($_.Value)" }
    }
    exit 0
}

function Invoke-Setup([switch]$WithTemplates) {
    # claude plugin eval passes only EVAL_* variables into its runs, so the kit's evals name Godot there.
    if (-not $env:GODOT_BIN -and $env:EVAL_GODOT_BIN) { $env:GODOT_BIN = $env:EVAL_GODOT_BIN }
    $version, $release = $info.GodotVersion -split '-', 2
    # A Godot you point at yourself (GODOT_BIN) is used as-is. Exports also need matching export templates; when they
    # are already installed (Godot's editor installs them into the same folder), your Godot is used for exports too.
    $templatesReady = Test-Path -LiteralPath (Join-Path (Get-GodotPaths $version ($release ? $release : 'stable') $info.IsCSharp).TemplatesDir 'version.txt')
    if ((Test-OwnGodotBin) -and (-not $WithTemplates -or $templatesReady)) {
        # An SDK the kit installed before is used. Only setup itself installs one (doctor's fix for a missing one), and none on Windows.
        # Before the roll-forward, which goes by the runtimes of the .NET chosen here.
        $rollForward = ''
        if ($info.IsCSharp) {
            if ($Command -eq 'setup' -and -not $IsWindows) { Install-DotnetSdks @($info.DotnetChannels) -DownloadOnly } else { $null = Select-Dotnet @($info.DotnetChannels) }
            $rollForward = "  DOTNET_ROLL_FORWARD=$(Set-DotnetRollForward ([int](Get-GodotDotnetChannel $info.GodotVersion).Split('.')[0]) $info.DotnetTarget)"
        }
        Write-CiLog "Using GODOT_BIN=$env:GODOT_BIN$rollForward"
        return
    }
    Write-GodotFallback
    if ($env:GODOT_BIN -and $WithTemplates) { Write-CiLog "No export templates for $($info.GodotVersion) yet; installing the kit's own Godot and its templates" }
    Install-GodotTools -Version $version -Release ($release ? $release : 'stable') -Templates:$WithTemplates -Mono $info.IsCSharp -DotnetChannels @($info.DotnetChannels) -DotnetTarget $info.DotnetTarget
    $env:HYPERDOT_INSTALLED = '1'
}

# Before the import and the build, which cost seconds to minutes: a preset whose export template is not installed fails now.
function Assert-ExportTemplates {
    $version, $release = $info.GodotVersion -split '-', 2
    $dir = (Get-GodotPaths $version ($release ? $release : 'stable') $info.IsCSharp).TemplatesDir
    $details = Get-ExportPresetDetails $info.ProjectDir
    foreach ($name in $presets) {
        if (-not $details.Contains($name)) { continue }
        $missing = @(Get-MissingExportTemplates $details[$name] $dir)
        if ($missing.Count -gt 0) {
            Stop-GodotCi "Export '$name' has no export template at $($missing[0] -replace '\\', '/'); install Godot's export templates for this version and platform" 'export-template-missing'
        }
    }
}

function Invoke-Build {
    # GUT whenever GUT tests exist, not only for the gut runner: validate loads those scripts too.
    $needsGut = $info.Runners -contains 'gut' -or @(Get-GutTestFiles $info.ProjectDir).Count -gt 0
    if ($needsGut) {
        # An addon this suite installed carries a version stamp and is kept in step with the Godot version
        # (GUT releases are tied to one Godot minor). One without a stamp is the user's own and is left alone.
        $gut = Join-Path $info.ProjectDir 'addons/gut'
        $userManaged = (Test-Path -LiteralPath (Join-Path $gut 'gut_cmdln.gd')) -and -not (Test-Path -LiteralPath (Join-Path $gut '.hyperdot-version'))
        if (-not $userManaged) {
            # The GUT must run on the Godot that will run the tests: the user's own GODOT_BIN when there is one, not the
            # version the project was saved by (#731: a 4.2 GODOT_BIN got the GUT of the kit's 4.8, which does not compile
            # on 4.2, and test hung until the time limit; Get-GutTag stops at once for a minor it has no release for).
            $gutGodot = Get-OwnGodotBinMinor
            if (-not $gutGodot) { $gutGodot = $info.GodotVersion }
            Install-Addon $info.ProjectDir "gut@$(Get-GutTag $gutGodot)"
        }
    }
    if ($info.Solution) {
        Start-LogGroup "dotnet build $($info.Solution)"
        $buildLog = [System.IO.Path]::GetTempFileName()
        if (Test-NoInstall) { Restore-InstalledPackages $info.Solution }
        $code = Invoke-Logged dotnet (@('build', $info.Solution, '-c', 'Debug') + @(if (Test-NoInstall) { '--no-restore' })) $buildLog
        Stop-LogGroup
        if ($code -ne 0) {
            $diagnostics = @(Get-DotnetDiagnostics $buildLog)
            Set-JsonField diagnostics $diagnostics
            # Without -Quiet the compiler's own output, just above, says where.
            if ($Quiet) {
                foreach ($d in $diagnostics | Select-Object -First 10) { Write-Console "  $($d.file)$(if ($d.line) { ":$($d.line)" }): $($d.code) $($d.message)" }
            }
            $locked = Get-LockedFileProblem @(Get-Content -LiteralPath $buildLog)
            Stop-GodotCi "dotnet build exited with $code$(if ($locked) { ": $locked" })" 'build-failed'
        }
    } else {
        Write-CiLog 'No .sln/.csproj; skipping dotnet build (GDScript-only project)'
    }
    Start-LogGroup 'Godot import'
    $log = [System.IO.Path]::GetTempFileName()
    # Godot crashes now and then during the import (Invoke-GodotRetried); a crash is repeated, a failure is not.
    $godotRun = Invoke-GodotRetried @('--headless', '--path', $info.ProjectDir, '--import') $log 'import'
    $code = $godotRun.Code
    if ($godotRun.Retries) { Set-JsonField importRetried $godotRun.Retries }
    Stop-LogGroup
    if ($code -ne 0) {
        Set-EngineErrors @(Get-GodotErrorDetails @(Get-Content -LiteralPath $log))
        Stop-GodotCi "Godot import exited with $code" 'import-failed'
    }
    # Godot loads internationalization/locale/translations at startup, before this import has made the .translation files
    # from their CSV, so a fresh checkout of a localized game always logs "Cannot open file" for them. Only those whose
    # file exists now are dropped: a translation that is still missing fails as before.
    $madeByImport = @(foreach ($line in Get-GodotLogErrors $log) {
        if ($line -match "(Cannot open file '|Failed loading resource: )(?<res>res://[^']+\.translation)'?\.?\s*$" -and
            (Test-Path -LiteralPath (Join-Path $info.ProjectDir $Matches.res.Substring(6)))) { $line.Trim() }
    })
    # A first import of a fresh checkout prints errors that the import itself resolves (a font's .fontdata, a theme that loaded
    # before it, a class cache not built yet) and that a second import no longer prints. So errors judge the project only
    # after one more import on the warm cache; a real error is printed again and still fails.
    if (@(Get-GodotLogErrors $log | Where-Object { $_.Trim() -notin $madeByImport }).Count -gt 0) {
        Write-CiLog 'Godot import printed errors; importing once more on the imported cache before judging them'
        Set-JsonField importRepeated $true
        $first = $log
        $log = [System.IO.Path]::GetTempFileName()
        $godotRun = Invoke-GodotRetried @('--headless', '--path', $info.ProjectDir, '--import') $log 'import'
        if ($godotRun.Code -ne 0) {
            Set-EngineErrors @(Get-GodotErrorDetails @(Get-Content -LiteralPath $log))
            Stop-GodotCi "Godot import exited with $($godotRun.Code)" 'import-failed'
        }
        Remove-Item -LiteralPath $first -ErrorAction SilentlyContinue
        $madeByImport = @()
    }
    Assert-GodotLogClean $log 'Import' -Expected $madeByImport
    Write-CiLog 'Build OK'
}

# -Results is wiped before each run, so refuse folders whose loss would hurt: the current folder, the
# project, anything containing either, or a drive root; and any folder, inside the project or not, with files in it that are
# not from a test run (Get-ForeignResultItems), such as -Results test, which would delete the game's tests, or -Results ~/Documents.
function Assert-SafeToClear([string]$Dir) {
    $norm = { param($p) ([System.IO.Path]::GetFullPath($p).TrimEnd('\', '/') -replace '\\', '/') + '/' }
    $target = & $norm $Dir
    foreach ($precious in $PWD.Path, $info.ProjectDir) {
        if ((& $norm $precious).StartsWith($target, [StringComparison]::OrdinalIgnoreCase)) {
            Stop-GodotCi "-Results $Dir would delete $precious; point it at a dedicated folder such as test-results" 'unsafe-results-dir'
        }
    }
    $items = @(Get-ForeignResultItems ([System.IO.Path]::GetFullPath($Dir)))
    if ($items.Count -gt 0) {
        $other = if ((Split-Path $target.TrimEnd('/') -Leaf) -eq 'test-results') { 'hyperdot-results' } else { 'test-results' }
        Stop-GodotCi ("-Results $Dir would delete $($items.Count) item(s) that are not from a test run ($(@($items | Select-Object -First 3 | ForEach-Object Name) -join ', '));" +
            " point it at a new or empty folder, or one of earlier test results, such as $other") 'unsafe-results-dir'
    }
}

function Invoke-Tests {
    if ($info.Runners.Count -eq 0) { Write-CiLog 'No test runners detected or selected; build only'; if ($PlantBugs -gt 0) { Invoke-PlantedBugsReport $info $PlantBugs $PlantIn $Filter ([System.IO.Path]::GetFullPath($Results)) }; return }
    $collect = $Coverage -or $MinCoverage -gt 0
    $resultsDir = [System.IO.Path]::GetFullPath($Results)
    # quarantine.json: tests that still run but do not fail the run, each with an owner and an end date. A broken file stops
    # the run rather than being half applied; an entry past its date no longer applies.
    $quarantine = Read-Quarantine $info.ProjectDir
    if ($quarantine.Problems.Count -gt 0) { Stop-GodotCi "$($quarantine.File): $($quarantine.Problems -join '; ')" 'invalid-quarantine' }
    foreach ($q in $quarantine.Entries | Where-Object Expired) {
        Write-CiLog "The quarantine of $($q.Runner) $($q.Name) ended on $($q.Until) (owner $($q.Owner)): it counts again. Fix the test or delete it, then remove the entry"
    }
    # Everything but the log this run is writing and a .gdignore, which keeps Godot out of the folder.
    if (Test-Path -LiteralPath $resultsDir) {
        Get-ChildItem -LiteralPath $resultsDir -Force | Where-Object { $_.Name -notin 'hyperdot.log', '.gdignore' } | Remove-Item -Recurse -Force
    }
    $runnerSeconds = [ordered]@{}   # per runner, retries included: telemetry's slowest runners
    $runs = @(foreach ($runner in $info.Runners) {
        $runnerWatch = [System.Diagnostics.Stopwatch]::StartNew()
        Invoke-TestRunnerWithRetry -Runner $runner -Info $info -ResultsDir (Join-Path $resultsDir $runner) -Retry $Retry -Quarantine $quarantine.Entries `
            -Filter $Filter -Coverage ($collect -and $runner -notin 'gut', 'smoke', 'validate', 'flows', 'architecture', 'juice', 'playthrough', 'l10n', 'data', 'textsize', 'layout', 'placement', 'art') -Frames $Frames -GameArgs $GameArgs -FixedFps $FixedFps
        $runnerSeconds[$runner] = [math]::Round($runnerWatch.Elapsed.TotalSeconds, 1)
    })
    # A report that cannot be made does not lose the results: they are written first, and the run fails on it at the end (#541).
    $report = if ($collect) { Invoke-CoverageStep {
        $gutRun = @($runs | Where-Object { $_.Runner -eq 'gut' -and $_.Ok })
        if ($gutRun) { Invoke-GutCoverage ([System.IO.Path]::GetFullPath($info.ProjectDir)) (Join-Path $resultsDir 'gut') $Filter $gutRun[0] }
        Merge-Coverage $resultsDir } } else { $null }
    $percent = if ($report) { $report.Value } else { $null }
    $coverageError = if ($report) { $report.Error } else { $null }
    Write-RunSummary $resultsDir $info $runs $percent $MinCoverage $coverageError
    # The same results as JUnit only, in one folder, for CI systems that read JUnit only.
    $junitDir = Export-JUnitReports $resultsDir @($runs | ForEach-Object Runner)
    if ($junitDir) { Set-JsonField junitDir $junitDir }
    # Which failures this run added, kept or fixed, against the last run with the same runners and -Filter.
    # Whether this was a full run: an explicit -Runners list is compared with what detection selects.
    $detected = @(if ($info.AllRunners) { $info.Runners } elseif (-not $Filter -and -not $info.ContentRun) {
        Get-DetectedRunners $info.ProjectDir (Get-Content -LiteralPath (Join-Path $info.ProjectDir 'project.godot') -Raw) $info.Solution })
    $scope = Get-TestScope $info.Runners $Filter -Content:$info.ContentRun -Detected $detected
    $skipped = Get-SkippedIds $runs
    $failing = Get-FailureIds $runs
    $flakyIds = @(foreach ($r in $runs) { foreach ($f in $r.Flaky) { "$($r.Runner)|$($f.Name)" } })
    $quarantinedIds = @(foreach ($r in $runs) { foreach ($q in $r.Quarantined) { "$($r.Runner)|$($q.Name)" } })
    $delta = Get-FailureDelta $failing.Ids $failing.Truncated $scope @(Read-RunHistory $info.ProjectDir) @($flakyIds + $quarantinedIds) $skipped.Ids
    # Each runner's warning count, for the runner-warnings rules of workflow.json (the art runner's send status to /look).
    $runnerWarnings = [ordered]@{}
    foreach ($r in $runs) { $warned = @($r.Warnings | Where-Object { $_ }).Count; if ($warned) { $runnerWarnings[$r.Runner] = $warned } }
    Set-TestRunHistory $scope $failing @($runs | Where-Object { -not $_.Ok } | ForEach-Object Runner) -Extra ([ordered]@{
        retry = $Retry; coverage = $percent; runnerSeconds = $runnerSeconds; runnerWarnings = $runnerWarnings; flaky = @($flakyIds | Select-Object -First $script:FailureIdCap); quarantined = @($quarantinedIds | Select-Object -First $script:FailureIdCap)
        skipped = @($skipped.Ids); skippedCount = $skipped.Count })
    $deltaLine = Format-FailureDelta $delta
    if ($deltaLine) { Write-CiLog $deltaLine }
    Set-JsonField resultsDir $resultsDir
    Set-JsonField coverage ([ordered]@{ linePercent = $percent; minimum = $MinCoverage; error = $coverageError })
    Set-JsonField failureDelta $delta
    Set-JsonField retry $Retry
    Set-JsonField flaky @(foreach ($r in $runs) { foreach ($f in $r.Flaky) { [ordered]@{ runner = $r.Runner; name = $f.Name; message = $f.Message; failedAttempt = $f.FailedAttempt; passedAttempt = $r.Attempts } } })
    Set-JsonField quarantined @(foreach ($r in $runs) { foreach ($q in $r.Quarantined) {
        [ordered]@{ runner = $r.Runner; name = $q.Name; message = $q.Message; owner = $q.Owner; until = $q.Until; reason = $q.Reason } } })
    Set-JsonField runnerResults @(foreach ($result in $runs) {
        $entry = [ordered]@{ runner = $result.Runner; ok = $result.Ok; total = $result.Total; passed = $result.Passed; failed = $result.Failed
            reason = $(if ($result.PSObject.Properties['Reason']) { $result.Reason } else { $null })
            skipped = $result.Skipped; skippedTests = @($result.SkippedNames | Select-Object -First 20); failures = @(foreach ($f in $result.Failures) {
                [ordered]@{ name = $f.Name; message = $f.Message; file = $f.File; line = $f.Line; details = $f.Details; problems = $f.Problems; truncated = $f.Truncated; report = $f.Report; new = (Get-FailureNewFlag $delta $result.Runner $f.Name) } })
            warnings = @($result.Warnings | Where-Object { $_ } | ForEach-Object { [ordered]@{ rule = $_.rule; file = $_.file; line = $_.line; message = $_.message } })
            attempts = $result.Attempts
            flaky = @(foreach ($f in $result.Flaky) { [ordered]@{ name = $f.Name; message = $f.Message; failedAttempt = $f.FailedAttempt } })
            quarantined = @(foreach ($q in $result.Quarantined) { [ordered]@{ name = $q.Name; message = $q.Message; owner = $q.Owner; until = $q.Until; reason = $q.Reason } }) }
        if ($result.PSObject.Properties['Glyphs']) { $entry['glyphs'] = $result.Glyphs }
        if ($result.PSObject.Properties['Inventory']) { $entry['inventory'] = @($result.Inventory) }
        if ($result.PSObject.Properties['Notes']) { $entry['notes'] = @($result.Notes) }
        $entry })

    $failed = @($runs | Where-Object { -not $_.Ok } | ForEach-Object { $_.Runner + $(if ($_.PSObject.Properties['Reason'] -and $_.Reason) { " ($($_.Reason))" }) })
    if ($failed.Count -gt 0) { Stop-GodotCi "Failed runners: $($failed -join ', ') (results in $resultsDir)" 'tests-failed' }
    # After tests-failed: a failing test is the first thing to fix, and coverage.error still names this one.
    if ($coverageError) { Stop-GodotCi "The tests passed, but the coverage report could not be made: $coverageError" 'coverage-tool-failed' }
    if ($MinCoverage -gt 0) {
        if ($null -eq $percent) { Stop-GodotCi "-MinCoverage $MinCoverage was set, but no coverage was collected" 'no-coverage' }
        if ($percent -lt $MinCoverage) { Stop-GodotCi "Line coverage $percent% is below the minimum of $MinCoverage%" 'coverage-below-minimum' }
        Write-CiLog "Line coverage $percent% meets the minimum of $MinCoverage%"
    }
    $excused = @(@($flakyIds | ForEach-Object { 'flaky' }) + @($quarantinedIds | ForEach-Object { 'quarantined' }) | Group-Object | ForEach-Object { "$($_.Count) $($_.Name)" })
    Write-CiLog "All runners passed: $($info.Runners -join ', ')$(if ($excused) { " ($($excused -join ', '): see above, not a clean pass)" })"
    # Only on a green run: a red one has something better to look at, and its gdUnit4 tests may not have run at all.
    $fixedFpsHint = Get-FixedFpsHint $info.ProjectDir $runnerSeconds $FixedFps $collect $Filter
    if ($fixedFpsHint) { Write-CiLog "Hint: $($fixedFpsHint.message)"; Set-JsonField fixedFpsHint $fixedFpsHint }
    if ($PlantBugs -gt 0) { Invoke-PlantedBugsReport $info $PlantBugs $PlantIn $Filter $resultsDir @($flakyIds + @($quarantine.Entries | Where-Object { -not $_.Expired } | ForEach-Object { "$($_.Runner)|$($_.Name)" })) }
}

# export -GameVersion, checked (and with auto, read from git) before Godot is downloaded, so a typo or a shallow clone
# fails in seconds: numbers, full, androidVersionCode, and with auto tag, commits and commit.
function Resolve-ExportVersion {
    if ($GameVersion -eq 'auto') {
        $version = Get-GitGameVersion $info.ProjectDir
    } else {
        $version = ConvertTo-GameVersion $GameVersion
        if ($null -eq $version) { Stop-GodotCi "-GameVersion '$GameVersion' does not start with a version number such as 1.2.3 (or is auto)" 'invalid-arguments' }
    }
    $version.androidVersionCode = Get-AndroidVersionCode $version.numbers
    if (@(Get-AndroidPresetNames).Count -gt 0 -and $null -eq $version.androidVersionCode) {
        $hint = if ($version.numbers -like '0.0.0*') { '; tag a release such as v0.1.0 first' } else { '' }
        Stop-GodotCi ("Android's version code is major*1,000,000 + minor*1,000 + patch, from 1 to 2,100,000,000 with minor and " +
            "patch under 1,000, and $($version.numbers) does not make one$hint") 'invalid-arguments'
    }
    return $version
}

# The presets this export makes that are for Android.
function Get-AndroidPresetNames {
    $details = Get-ExportPresetDetails $info.ProjectDir
    return @($presets | Where-Object { $details.Contains($_) -and $details[$_].Platform -eq 'Android' })
}

function Invoke-Export {
    if ($presets.Count -eq 0 -or @($info.Presets).Count -eq 0) { Stop-GodotCi "No export presets in $(Join-Path $info.ProjectDir 'export_presets.cfg')" 'no-presets' }
    $version = $script:ExportVersion
    $change = $null
    try {
        if ($version) {
            $numbers = $version.numbers; $full = $version.full
            # Godot exports only numbers and dots (anything else: a warning and 1.0.0.0 on Windows), and ignores override.cfg,
            # so project.godot itself is changed for the export and put back afterwards, by the next command if this one is
            # killed (lib/Version.ps1). Godot's dotnet publish reads the assembly versions from the environment (a <Version>
            # in the csproj would win); in a git checkout the .NET SDK appends +<commit> to the InformationalVersion by itself.
            $change = Open-VersionChange $info.ProjectDir
            $line = "config/version=`"$numbers`""
            $edits = @(@{ Name = 'project.godot'; Line = $line; Text = (Set-ProjectVersionLine ([System.IO.File]::ReadAllText((Join-Path $info.ProjectDir 'project.godot'))) $line) })
            # Android takes its version code from the preset (version/code), not from project.godot: set for this export
            # only too, as GameCI does.
            $android = @(Get-AndroidPresetNames)
            if ($android.Count -gt 0) {
                $code = $version.androidVersionCode
                $edits += @{ Name = 'export_presets.cfg'; Line = "version/code=$code"; Text = (Set-AndroidVersionCode ([System.IO.File]::ReadAllText((Join-Path $info.ProjectDir 'export_presets.cfg'))) $code) }
            }
            Write-VersionChange $change $full $edits
            $env:Version = $numbers; $env:InformationalVersion = $full
            Write-CiLog "Version $numbers ($full)"
            if ($android.Count -gt 0) { Write-CiLog "Android version code $code ($($android -join ', '))" }
            Set-JsonField gameVersion $version
            if ($GitHubOutput -and $env:GITHUB_OUTPUT) {
                Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value @("version=$full", "android-version-code=$($version.androidVersionCode)")
            }
        }
        Invoke-ExportPresets
    } finally {
        Remove-Item Env:Version, Env:InformationalVersion -ErrorAction SilentlyContinue
        if ($change) { Close-VersionChange $change }
    }
}

# Godot keeps each scene and resource it converts for an export in .godot/exported, and prints what is wrong with one only
# while it converts it: the next export would take it from there and pass with the same broken scene (#544). Without its
# index (file_cache) Godot converts them all again. So it goes after an export that printed errors, also ones that are
# ignored now, and before a crashed export is repeated: the crashed try may have printed them.
function Clear-ExportCache([string]$ProjectDir) {
    $cache = Join-Path $ProjectDir '.godot/exported'
    if (-not (Test-Path -LiteralPath $cache)) { return }
    foreach ($index in @(Get-ChildItem -LiteralPath $cache -Recurse -File -Filter 'file_cache')) { Remove-Item -LiteralPath $index.FullName -Force }
}

# The exclude_filter line that leaves GUT and the GUT tests out of a preset that packs GUT; nothing for any other preset.
# A preset that does not export all resources lists what it packs in several ways; there the export's log says it.
# Only a test folder is named whole: any other folder with tests in it can hold the game's own code, so its tests are named.
function Get-GutExcludeFilter([string]$ProjectDir, $Preset, [string]$LogFile) {
    if (-not (Test-Path -LiteralPath (Join-Path $ProjectDir 'addons/gut/gut_cmdln.gd'))) { return }
    if (Test-ExportFilterMatch 'addons/gut/gut_loader_the_scene.tscn' $Preset.ExcludeFilter) { return }
    if ($Preset.ExportFilter -ne 'all_resources' -and -not @(Select-String -LiteralPath $LogFile -Pattern 'gut_loader_the_scene' -SimpleMatch).Count) { return }
    $tests = @(Get-GutTestFiles $ProjectDir | ForEach-Object { [System.IO.Path]::GetRelativePath($ProjectDir, $_.FullName) -replace '\\', '/' } |
        Where-Object { -not (Test-ExportFilterMatch $_ $Preset.ExcludeFilter) } |
        ForEach-Object { if ($_ -match '^(?<folder>tests?)/') { "$($Matches.folder)/*" } else { $_ } } | Sort-Object -Unique)
    $filters = @($Preset.ExcludeFilter -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) + 'addons/gut/*' + $tests
    return "exclude_filter=`"$($filters -join ', ')`""
}

function Invoke-ExportPresets {
    $exports = @()
    $warnings = [System.Collections.Generic.List[string]]::new()
    $details = Get-ExportPresetDetails $info.ProjectDir
    $bakerPresets = @(Get-ShaderBakerPresets $info.ProjectDir)
    # A web export's icons or a whole previous build would be packed into the next export.
    Add-OutputGdignore $Output $info.ProjectDir
    foreach ($name in $presets) {
        if (-not $details.Contains($name)) { Stop-GodotCi "Preset '$name' not found; the project has: $($info.Presets -join ', ')" 'preset-not-found' }
        $presetInfo = $details[$name]
        if (-not $presetInfo.ExportPath) { Stop-GodotCi "Preset '$name' has no export path; set it in Project > Export (export_path in export_presets.cfg)" 'export-no-path' }
        $dir = Join-Path ([System.IO.Path]::GetFullPath($Output)) (ConvertTo-SafeName $name)
        New-Item -ItemType Directory -Force $dir | Out-Null
        $file = Join-Path $dir (Split-Path $presetInfo.ExportPath -Leaf)

        Start-LogGroup "Export '$name' -> $file"
        $log = [System.IO.Path]::GetTempFileName()
        # Godot 4.7.2 headless sometimes aborts (134) at shutdown after a finished export; the export is repeated then.
        $mode = if ($DebugBuild) { '--export-debug' } else { '--export-release' }
        # The shader baker (#419) runs only in a Godot that draws with a RenderingDevice renderer: a headless export skips it
        # without a word. A preset that turns it on is exported with a display and the renderer the game draws with.
        $baker = @($bakerPresets | Where-Object { $_.Name -eq $name -and $_.Enabled -and $_.Renderer -in 'forward_plus', 'mobile' })
        $bakeWith = if ($baker.Count -and -not ($IsLinux -and -not $env:DISPLAY -and -not $env:WAYLAND_DISPLAY)) { $baker[0].Renderer } else { '' }
        $clearCache = { Clear-ExportCache $info.ProjectDir }
        $headlessArgs = @('--headless', '--path', $info.ProjectDir, $mode, $name, $file)
        $noDisplay = ''
        if ($bakeWith) {
            # One try first: when Godot cannot open the display (DISPLAY or WAYLAND_DISPLAY set, nothing answering) it exits
            # with 255, which the crash retry would repeat twice; then export headless, unbaked. Dummy audio: an export plays
            # nothing, and on a runner without a sound device ALSA's open fails ("status < 0 ... ERR_CANT_OPEN", an engine error).
            $first = Invoke-Logged $env:GODOT_BIN @('--path', $info.ProjectDir, '--rendering-method', $bakeWith, '--audio-driver', 'Dummy', $mode, $name, $file) $log
            if ($first -ne 0 -and @(Select-String -LiteralPath $log -Pattern 'Unable to create DisplayServer' -SimpleMatch).Count) {
                $noDisplay = 'Godot could not open the display'
                $bakeWith = ''
                $godotRun = Invoke-GodotRetried $headlessArgs $log "export '$name'" $file -BeforeRetry $clearCache
            } elseif ($first -ge 128 -or $first -lt 0) {
                Write-CiLog "Godot crashed during export '$name' (exit $first); retrying"
                & $clearCache
                Remove-JobOutput $file
                $godotRun = Invoke-GodotRetried @('--path', $info.ProjectDir, '--rendering-method', $bakeWith, '--audio-driver', 'Dummy', $mode, $name, $file) $log "export '$name'" $file -BeforeRetry $clearCache
                $godotRun.Retries++
            } else {
                $godotRun = [pscustomobject]@{ Code = $first; Retries = 0 }
            }
        } else {
            $godotRun = Invoke-GodotRetried $headlessArgs $log "export '$name'" $file -BeforeRetry $clearCache
        }
        $code = $godotRun.Code
        Stop-LogGroup
        if (@(Select-String -LiteralPath $log -Pattern 'ERROR:' -SimpleMatch -CaseSensitive).Count) { Clear-ExportCache $info.ProjectDir }
        $withoutGut = Get-GutExcludeFilter $info.ProjectDir $presetInfo $log
        if ($withoutGut) {
            $warnings.Add("Export '$name' packs addons/gut, the test framework; leave it out with this line in export_presets.cfg: $withoutGut")
            Write-CiLog "WARNING: $($warnings[-1])"
            Set-JsonField warnings $warnings.ToArray()
        }
        if ($code -ne 0) {
            Set-EngineErrors @(Get-GodotErrorDetails @(Get-Content -LiteralPath $log))
            $template = Get-MissingExportTemplate $log
            if ($template) { Stop-GodotCi "Export '$name' has no export template at $template; install Godot's export templates for this version and platform" 'export-template-missing' }
            $keystore = Get-MissingExportKeystore $log
            if ($keystore) { Stop-GodotCi (Get-KeystoreHint $name $keystore) 'export-no-keystore' }
            $reason = Get-ExportFailureReason $log
            Stop-GodotCi "Export '$name' exited with $code$(if ($godotRun.Retries) { " after $($godotRun.Retries) retries of a crash" })$(if ($reason) { ": $reason" })" 'export-failed'
        }
        if (-not (Test-Path -LiteralPath $file)) { Stop-GodotCi "Export '$name' finished but $file was not created" 'export-failed' }
        # GUT 9.7.1 has a scene (gut_loader_the_scene.tscn) with a plain Resource for a script, and Godot says so without naming it.
        $hint = if ($withoutGut -and "$(Get-GodotLogErrors $log)" -match 'Cannot set object script') {
            "; GUT's own gut_loader_the_scene.tscn causes this one, and the preset packs addons/gut: set $withoutGut in export_presets.cfg. If it stays, a scene of the game causes it too"
        } else { '' }
        Assert-GodotLogClean $log "Export '$name'" -Hint $hint
        # A C# export that could not build its code still exits 0 (Godot 4.7.2 with no .sln: "completed with
        # warnings"), and the game ships without its C#. On desktop the code sits in data_<Name>_<platform>_<arch>/.
        if ($info.IsCSharp -and $presetInfo.Platform -in 'Windows Desktop', 'Linux', 'Linux/X11' -and
            -not @(Get-ChildItem -LiteralPath $dir -Directory -Filter 'data_*' | Where-Object { @(Get-ChildItem -LiteralPath $_.FullName -Filter '*.dll').Count -gt 0 }).Count) {
            Stop-GodotCi "Export '$name' has no data_* folder with the game's C# assembly: the build would run without its code" 'export-failed'
        }
        $unsigned = Get-UnsignedAndroidWarning $presetInfo
        if ($unsigned) {
            $warnings.Add($unsigned)
            Set-JsonField warnings $warnings.ToArray()
            Write-CiLog "WARNING: $unsigned"
        }
        # The licence notices the game must ship (credits command), next to the executable.
        $notices = Join-Path $info.ProjectDir 'THIRD-PARTY-NOTICES.txt'
        if (Test-Path -LiteralPath $notices) { Copy-Item -LiteralPath $notices -Destination $dir -Force }
        # What makes the build big: the folder item by item, and the pack by folder and by kind of source file.
        $size = Get-ExportSizeBreakdown $dir
        Write-CiLog ("Exported {0:N1} MB to {1}" -f ($size.bytes / 1MB), $dir)
        if ($size.pack -and -not $size.pack.encrypted) {
            Write-CiLog "  $($size.pack.file): $(@($size.pack.byFolder | Select-Object -First 5 | ForEach-Object { '{0} {1:N1} MB' -f $_.folder, ($_.bytes / 1MB) }) -join ', ')"
        }

        $entry = [ordered]@{ preset = $name; platform = $presetInfo.Platform; file = $file; size = $size }
        if ($DebugBuild) { $entry.debug = $true }
        if ($godotRun.Retries) { $entry.retried = $godotRun.Retries }
        if ($baker.Count) {
            # Godot logs a "Baking shaders" progress step when it bakes; without Vulkan (or Metal, D3D12) it falls back to
            # OpenGL and bakes nothing.
            $baked = [bool]$bakeWith -and @(Select-String -LiteralPath $log -Pattern 'Baking shaders' -SimpleMatch).Count -gt 0
            $why = if ($baked) { $null } elseif (-not $bakeWith) { "no display$(if ($noDisplay) { " ($noDisplay)" }): a headless Godot cannot bake (on Linux start Xvfb :99 & and set DISPLAY=:99)" } else { "Godot did not bake with $bakeWith here (no Vulkan, Metal or D3D12 driver?)" }
            $entry.shaderBaker = [ordered]@{ enabled = $true; renderer = $baker[0].Renderer; baked = $baked; reason = $why }
            Write-CiLog $(if ($baked) { "Shader baker: shaders baked for $bakeWith" } else { "WARNING: '$name' turns the shader baker on, but this build has no baked shaders: $why" })
        }
        if ($presetInfo.Platform -eq 'Web') {
            $entry.web = Get-WebBuildSize $dir
            Write-CiLog "Web build: $($entry.web.rawMb) MB, $($entry.web.gzipMb) MB gzipped"
        }
        if ($Run) { $entry.run = [ordered]@{ launched = $false; reason = 'its launch failed: see error'; warning = $null } }
        $exports += $entry
        Set-JsonField exports $exports
        if ($Run -and $presetInfo.Platform -eq 'Web') {
            if ($GpuValidation) { Write-CiLog "-GpuValidation: the browser renders '$name' with WebGL, which has no validation layers; not validated" }
            Test-WebExport $name $presetInfo $dir $(if ($DebugBuild) { $file })
        }
        elseif ($Run) { Test-ExportedBuild $name $presetInfo.Platform $file $entry }
        if ($Run -and $script:HistoryExtra.launched.Contains($name)) { $entry.run.launched = $true; $entry.run.reason = $null }
    }
    foreach ($entry in $exports) { if ($Run -and $entry.run.warning) { $warnings.Add($entry.run.warning) } }
    if ($warnings.Count) { Set-JsonField warnings $warnings.ToArray() }
    # -Run asks whether the builds start: a skipped launch must not read as a passed one.
    $skipped = @($exports | Where-Object { $Run -and -not $_.run.launched })
    if ($skipped.Count -eq 0) { return }
    $named = @($skipped | ForEach-Object { "'$($_.preset)' ($($_.run.reason))" }) -join ', '
    if ($skipped.Count -eq $exports.Count) {
        Stop-GodotCi "-Run launched none of the exported builds: $named. The exports are done, but nothing shows that they start; leave out -Run to only export" 'export-run-skipped'
    }
    $message = "Exported but not launched: $named"
    $warnings.Add($message)
    Set-JsonField warnings $warnings.ToArray()
    Write-CiLog "WARNING: $message"
}

# Opens a web export in real browsers. Release builds skip script errors silently (a call on null just does nothing),
# so a debug export of the same preset is what gets played (export -DebugBuild passes the one it made as $DebugFile);
# a threads build is served with the headers it needs.
function Test-WebExport([string]$Name, $Preset, [string]$ReleaseDir, [string]$DebugFile = '') {
    if ($DebugFile) { $debugDir = Split-Path $DebugFile }
    else {
        $debugDir = "$ReleaseDir-debug"
        New-Item -ItemType Directory -Force $debugDir | Out-Null
        $log = [System.IO.Path]::GetTempFileName()
        Start-LogGroup "Export '$Name' (debug, for the browser run)"
        $debugFile = Join-Path $debugDir (Split-Path $Preset.ExportPath -Leaf)
        $code = (Invoke-GodotRetried @('--headless', '--path', $info.ProjectDir, '--export-debug', $Name, $debugFile) $log "debug export '$Name'" $debugFile).Code
        Stop-LogGroup
        if ($code -ne 0) { Stop-GodotCi "Debug export of '$Name' exited with $code" 'export-failed' }
    }
    $threads = "$($Preset.Options['variant/thread_support'])" -eq 'true'
    $runs = Invoke-WebSmoke $debugDir (Split-Path $Preset.ExportPath -Leaf) @($Browser | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) $threads (Join-Path $debugDir 'screenshot')
    $all = @($script:JsonDoc['webRuns'] | Where-Object { $_ }) + @(foreach ($r in $runs) { $r.preset = $Name; $r })
    Set-JsonField webRuns $all
    foreach ($r in $runs) {
        Write-CiLog "$Name in $($r.browser): $(if ($r.ok) { "started in $($r.startMs) ms" } else { 'FAILED' })$(if ($r.renderer) { ", $($r.renderer)" })"
        foreach ($e in @($r.errors)) { Write-CiLog "  $e" }
    }
    $setup = @($runs | Where-Object { "$($_.errors)" -match '\[setup\]' })
    if ($setup) { Stop-GodotCi "Could not open '$Name' in $(@($setup | ForEach-Object browser) -join ', '): $(@($setup[0].errors) -join '; ')" 'no-browser' }
    $failed = @($runs | Where-Object { -not $_.ok })
    if ($failed) { Stop-GodotCi "The web build '$Name' failed in $(@($failed | ForEach-Object browser) -join ', '): $(@($failed[0].errors | Select-Object -First 3) -join '; ')" 'web-run-failed' }
    $script:HistoryExtra.launched.Add($Name)
}

# Launches the exported game headless, as a player would get it, and fails on any engine error. This catches
# what the editor hides: missing assets, code trimmed from the build, test-only dependencies. With -GpuValidation it runs
# with a window instead, since a headless run draws nothing, and its validation is reported in the export's entry.
function Test-ExportedBuild([string]$Name, [string]$Platform, [string]$File, $Entry) {
    if (-not (Test-CanRunPlatform $Platform)) {
        $Entry.run.reason = Get-NoLaunchReason $Platform
        Write-CiLog "The '$Name' build was not launched: $($Entry.run.reason)"
        return
    }
    if (-not $IsWindows) { Invoke-Checked chmod @('+x', $File) }
    $launch = if ($GpuValidation) {
        Assert-Display 'export -Run -GpuValidation'
        @('--audio-driver', 'Dummy') + @(Get-GpuValidationArgs -On) + @('--quit-after', "$Frames")
    } else { @('--headless', '--quit-after', "$Frames") }
    Start-LogGroup "Run exported '$Name' ($Frames frames$(if ($GpuValidation) { ', GPU validation' }))"
    $log = [System.IO.Path]::GetTempFileName()
    # A release build ignores -s, so nothing marks its last frame: a build that hangs, in the run or on quitting, is stopped at a
    # limit of its own (5 minutes to start, then 5 frames a second), not after the 30 minutes any program gets (#495).
    $limit = 300 + [int][math]::Ceiling($Frames / 5)
    # Nor does anything say that it quit before that frame. But with --frame-delay Godot sleeps after every frame, so a build that played
    # them all cannot have ended sooner than those sleeps add up to, on any machine: a slow one only takes longer, and may hide an early
    # quit. About 2 s in all, at least 5 ms a frame (a headless Godot sleeps 7 ms anyway) and at most 100 (#532).
    $delayMs = [math]::Clamp([int][math]::Ceiling(2000 / $Frames), 5, 100)
    $leastSec = 0.8 * ($Frames - 1) * $delayMs / 1000   # the last frame left out, and a sleep that a coarse timer cuts short
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    $code = Invoke-Logged $File (@($launch) + @('--frame-delay', "$delayMs") + $(if ($GameArgs) { @('--') + $GameArgs })) $log -TimeoutSec $limit
    $ranSec = $watch.Elapsed.TotalSeconds
    Stop-LogGroup
    if ($code -eq 124) { Stop-GodotCi "The exported '$Name' build did not exit after its $Frames frames and was stopped: it hangs, in the run or on quitting (a thread joined in _exit_tree). A slow build needs a higher HYPERDOT_TIMEOUT" 'export-failed' }
    if ($code -ne 0) { Stop-GodotCi "The exported '$Name' build exited with $code" 'export-failed' }
    $validation = if ($GpuValidation) { Get-GpuValidation @(Get-Content -LiteralPath $log) } else { $null }
    if ($validation) { $Entry['gpuValidation'] = $validation.Report; Assert-GpuValidation $validation.Report "The exported '$Name' build" }
    Assert-GodotLogClean $log "The exported '$Name' build" -Expected $(if ($validation) { $validation.Lines } else { @() })
    # A warning, not a failure: whether an early quit is seen depends on how fast the machine starts the build.
    if ($ranSec -lt $leastSec -and -not (Test-QuitByDesign $log)) {
        $Entry.run.warning = "The exported '$Name' build quit by itself after $([math]::Round($ranSec, 1)) s, before its $Frames frames: a failed start-up check, or a relaunch through a store's client? A game that ends on purpose prints '$($script:QuitByDesignLine)' before it quits"
        Write-CiLog "WARNING: $($Entry.run.warning)"
    } else { Write-CiLog "Exported '$Name' build ran without errors ($Frames frames at most)" }
    $script:HistoryExtra.launched.Add($Name)
}

Write-CiLog "Project $($info.ProjectDir) | Godot $($info.GodotVersion) | solution $(if ($info.Solution) { $info.Solution } else { 'none' }) | runners $(if ($info.Runners) { $info.Runners -join ',' } else { 'none' })"
# Before any run log or history: flags that belong to another command.
if (($Handoff -or $Checked -or $Verdict) -and ($Command -ne 'status' -or -not $Handoff) -and ($Command -ne 'plan' -or $Do -ne 'check' -or $Handoff)) {
    Stop-GodotCi '-Handoff, -Checked and -Verdict go together, with status: status -Handoff <subagent> -Checked <what> -Verdict <answer>; plan -Do check takes -Checked and -Verdict too' 'invalid-arguments'
}
if ($Handoff -and $SaveStructure) { Stop-GodotCi 'status takes -Handoff or -SaveStructure, not both: each records one thing instead of reporting' 'invalid-arguments' }
# Before any slow setup: refuse a -Results folder that wiping would hurt.
if ($Command -eq 'test') { Assert-SafeToClear $Results }
if ($Command -eq 'test' -and $FixedFps -gt 0) {
    # Only these runners start a Godot that takes the flag; GUT, GoDotTest and flows run in real time either way.
    $fixedFpsRunners = @($info.Runners | Where-Object { $_ -in 'smoke', 'dotnet', 'gdunit4' })
    $fixedFpsWarning = Get-FixedFpsWarning $info.ProjectDir $FixedFps
    if ($fixedFpsRunners.Count -eq 0) { $fixedFpsWarning = "-FixedFps reaches only smoke and the gdUnit4 tests (dotnet, gdunit4), and none of them runs here ($(@($info.Runners) -join ', ')): it changes nothing" }
    if ($fixedFpsWarning) { Write-CiLog "WARNING: $fixedFpsWarning" }
    Set-JsonField fixedFps ([ordered]@{ fps = $FixedFps; physicsTicksPerSecond = (Get-PhysicsTickRate $info.ProjectDir); runners = $fixedFpsRunners; warning = $fixedFpsWarning })
}
# bench and audio -Mix run one scene. -Scene a,b arrives as one "a,b" string with pwsh -File: split it as shot does, and
# refuse several scenes rather than quietly measure the first.
$scenes = @($Scene | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if ($Command -in 'bench', 'audio', 'clip' -and $scenes.Count -gt 1) {
    Stop-GodotCi "$Command runs one scene, but -Scene names $($scenes.Count): $($scenes -join ', '). Run $Command once per scene" 'invalid-arguments'
}
# bench -Sweep, checked before Godot is set up.
$benchSweep = if ($Sweep) { ConvertFrom-BenchSweep $Sweep } else { $null }
$benchExpect = @(if ($Command -eq 'bench' -and $PSBoundParameters.ContainsKey('Expect')) { ConvertFrom-BenchExpect $Expect $benchSweep })
if ($PSBoundParameters.ContainsKey('Rounds')) {
    if (-not $benchSweep) { Stop-GodotCi '-Rounds repeats a -Sweep; a single bench is one run (run it again to compare)' 'invalid-arguments' }
}
# deck runs everything at the Deck's own 1280x800.
if ($Command -eq 'deck' -and $Resolution -and $Resolution -ne '1280x800') {
    Stop-GodotCi "deck runs at the Steam Deck's 1280x800; leave out -Resolution $Resolution (bench and shot take other sizes)" 'invalid-arguments'
}
# export -Preset, checked against the project's presets before Godot's export templates are downloaded.
if ($Command -eq 'export') {
    if ($presets.Count -eq 0 -or @($info.Presets).Count -eq 0) { Stop-GodotCi "No export presets in $(Join-Path $info.ProjectDir 'export_presets.cfg')" 'no-presets' }
    $knownPresets = Get-ExportPresetDetails $info.ProjectDir
    foreach ($name in $presets) {
        if (-not $knownPresets.Contains($name)) { Stop-GodotCi "Preset '$name' not found; the project has: $($info.Presets -join ', ')" 'preset-not-found' }
        # Checked here, before Godot, templates and the solution cost minutes: the export names its file after the preset's path.
        if (-not $knownPresets[$name].ExportPath) { Stop-GodotCi "Preset '$name' has no export path; set it in Project > Export (export_path in export_presets.cfg)" 'export-no-path' }
    }
}
# Each command's results folder, which also holds its run log: -Results (test-results) for setup, build, test, export and
# credits; bench, soak and audio default to their own folder, and shot writes to -Output (screenshots).
$commandDefaults = @{ bench = 'bench-results'; soak = 'soak-results'; audio = 'audio-results'; deck = 'deck-results'; calendar = 'calendar-results' }
$commandResultsDir = [System.IO.Path]::GetFullPath($(
        if ($Command -eq 'shot') { if ($PSBoundParameters.ContainsKey('Output')) { $Output } else { 'screenshots' } }
        elseif ($Command -eq 'clip') { if ($PSBoundParameters.ContainsKey('Output')) { $Output } else { 'clips' } }
        elseif ($commandDefaults.ContainsKey($Command) -and -not $PSBoundParameters.ContainsKey('Results')) { $commandDefaults[$Command] }
        else { $Results }))
# From here to the end the run may hold the lock on its results folder. finally lets go of it on every way out, Ctrl+C in a
# PowerShell that stays open included. (Not indented: the block is the rest of the script.)
try {
if ($Command -in 'setup', 'build', 'test', 'export', 'bench', 'shot', 'audio', 'soak', 'credits', 'deck', 'clip') {
    # Before the log is opened, which would empty the other run's.
    if (Enter-ResultsLock $commandResultsDir) {
        if ($Command -eq 'deck') { Assert-DeckResultsDir $commandResultsDir }
        Start-RunLog (Join-Path $commandResultsDir 'hyperdot.log') -TestResults:($Command -eq 'test')
    } elseif ($Command -eq 'setup') { Write-CiLog "Another run is using $commandResultsDir, so this setup keeps no log there" }
    else {
        $folderFlag = if ($Command -in 'shot', 'clip') { '-Output' } else { '-Results' }
        Stop-GodotCi "Another run is using the results folder $commandResultsDir. Wait for it to finish, or give this one a folder of its own: $folderFlag <folder>" 'results-busy'
    }
    # setup writes nothing else there and may download for minutes: another command need not wait for it.
    if ($Command -eq 'setup') { Exit-ResultsLock }
    if ($Command -ne 'setup') { Start-RunHistory $Command $info.ProjectDir }
    # export's history line says whether builds were launched and which passed, from the start: a build or template
    # failure before any preset is a failed -Run too. plan's export-run gate reads it; a preset this machine cannot
    # launch is skipped by -Run and so never lands in launched.
    if ($Command -eq 'export') {
        $script:HistoryExtra = [ordered]@{ run = [bool]$Run; presets = [System.Collections.Generic.List[string]]::new([string[]]@($presets)); launched = [System.Collections.Generic.List[string]]::new() }
    }
}
# doctor and calendar write no run log (their findings are their output) but are recorded, so status's rules see when they last ran.
if ($Command -in 'doctor', 'calendar') { Start-RunHistory $Command $info.ProjectDir }
# Test results, screenshots, recordings and measurements of a run from the game's folder land inside it. For test this comes after
# Assert-SafeToClear, so the folder is the kit's, and before Godot imports the project; its wipe keeps the file.
if ($Command -in 'test', 'bench', 'shot', 'audio', 'soak', 'deck', 'calendar', 'clip') { Add-OutputGdignore $commandResultsDir $info.ProjectDir }
$script:ExportVersion = if ($Command -eq 'export' -and $GameVersion) { Resolve-ExportVersion } else { $null }
# What a run that starts Godot on the game changes in the game's files (git), listed in the JSON as changedProjectFiles.
if ($Command -in 'test', 'build', 'export', 'bench', 'shot', 'deck', 'soak', 'audio', 'playtest', 'clip' -and $script:JsonMode) {
    $changesBefore = Get-ProjectChangeSet $info.ProjectDir
    if ($null -ne $changesBefore) {
        $script:ChangeProbe = {
            $changed = @(Get-NewProjectChanges $changesBefore (Get-ProjectChangeSet $info.ProjectDir) | Select-Object -First 50)
            if ($changed.Count -gt 0) { Set-JsonField changedProjectFiles $changed }
        }
    }
}
switch ($Command) {
    'doctor' { Invoke-Doctor $info -ReportIssue:$ReportIssue }
    'init' {
        if ($SceneMerge) { Assert-SceneMergeProgram }
        $simulationFolders = @($Simulation -split ',' | ForEach-Object Trim | Where-Object { $_ })
        if ($PSBoundParameters.ContainsKey('Simulation')) { Assert-SimulationFolders $info.ProjectDir $simulationFolders }
        Initialize-Project $info
        if ($Agents -or $Plugin -or $CopySkills) { Add-AgentFiles $info $PSCommandPath ([bool]$CopySkills) $PluginSource $PSBoundParameters.ContainsKey('PluginSource') }
        if ($Mcp -ne 'none' -or $McpDiagnostics -or $McpAseprite) { Add-McpConfig $info $Mcp ([bool]$McpDiagnostics) $McpAseprite }
        if ($Promo) { New-PromoWorkflow $info }
        if ($SceneMerge) { Add-SceneMergeDriver $info }
        if ($PSBoundParameters.ContainsKey('Simulation')) { Add-SimulationRules $info.ProjectDir $simulationFolders }
        Write-CiLog "Done. Next: $(Format-KitCommand 'doctor'), then $(Format-KitCommand 'test')"
    }
    'plan' {
        $planLock = if ($Do -ne 'status') { Enter-PlanLock (Get-PlanPath $info) 60 } else { $true }
        if (-not $planLock) { Stop-GodotCi "Another run has been changing $(Get-PlanPath $info) for 60 s. Wait for it to finish, or stop it, and retry." 'plan-busy' }
        try { Invoke-Plan $info $Do $Id $Game $Title $Column $Board $Feature $Item $PlanProfile -GateId $Gate -PhaseId $Phase -Override:$Override -CheckedTree $Checked -Verdict $Verdict }
        finally { if ($planLock -is [System.IDisposable]) { $planLock.Dispose() } }
    }
    'status' { if ($Handoff) { Add-Handoff $info.ProjectDir $Handoff $Checked $Verdict } elseif ($SaveStructure) { Save-Structure $info } else { Invoke-Status $info } }
    'telemetry' { Invoke-Telemetry $info $Topic $Last }
    'palette' { Invoke-PaletteCommand -Info $info -OutputDir ([System.IO.Path]::GetFullPath($(if ($PSBoundParameters.ContainsKey('Output')) { $Output } else { Join-Path $info.ProjectDir 'style/palette' }))) }
    'promo' {
        if ($Do -eq 'clips') { Invoke-PromoClips -Info $info -Issue $Id -Dir $(if ($PSBoundParameters.ContainsKey('Results')) { $Results } else { 'clips' }) -DryRun ([bool]$DryRun) }
        else { Invoke-Promo $info ([bool]$DryRun) ([bool]$GitHubOutput) }
    }
    'clip' {
        Invoke-Setup; Invoke-Build
        Invoke-Clip -Info $info -Scene ($scenes -join ',') -Seconds $(if ($PSBoundParameters.ContainsKey('Seconds')) { $Seconds } else { 5 }) -Skip $Skip -Resolution $Resolution -Renderer $Renderer `
            -GameArgs $GameArgs -Label $Label -OutputDir $commandResultsDir
    }
    'calendar' { Invoke-Calendar -Info $info -Source $Source -Days $Days -Offline ([bool]$Offline) -Comparable $Comparable -ResultsDir $commandResultsDir }
    'setup' { Invoke-Setup -WithTemplates:$Templates }
    'build' { Invoke-Setup; Invoke-Build }
    'test' { Invoke-Setup; Invoke-Build; Invoke-Tests }
    'export' { Invoke-Setup -WithTemplates; Assert-ExportTemplates; Invoke-Build; Invoke-Export }
    'bench' {
        Invoke-Setup; Invoke-Build
        if ($benchSweep) {
            Invoke-BenchSweep -Info $info -Sweep $benchSweep -Scene ($scenes -join ',') -Seconds $Seconds -Warmup $Warmup -Resolution $Resolution -Uncapped:$Uncapped `
                -MaxFps $MaxFps -Headless:$Headless -BudgetMs $BudgetMs -Label $Label -GameArgs $GameArgs -HotspotCell $HotspotCell -ResultsDir $commandResultsDir `
                -MaxDrawCalls $MaxDrawCalls -MaxLoadMs $MaxLoadMs -GpuValidation:$GpuValidation -GpuProfile:$GpuProfile -Expect $benchExpect -Rounds $Rounds `
                -MaxAllocBytesPerFrame $MaxAllocBytesPerFrame
            break
        }
        Invoke-Bench -Info $info -Scene ($scenes -join ',') -Seconds $Seconds -Warmup $Warmup -Resolution $Resolution -Uncapped:$Uncapped `
            -MaxFps $MaxFps -Headless:$Headless -BudgetMs $BudgetMs -Label $Label -GameArgs $GameArgs -HotspotCell $HotspotCell -ResultsDir $commandResultsDir `
            -MaxDrawCalls $MaxDrawCalls -MaxLoadMs $MaxLoadMs -GpuValidation:$GpuValidation -GpuProfile:$GpuProfile -Expect $benchExpect -MaxAllocBytesPerFrame $MaxAllocBytesPerFrame
    }
    'shot' {
        $flows = @()
        if ($PSBoundParameters.ContainsKey('Flow')) {
            $notWith = @(foreach ($flag in 'Scene', 'Frames', 'Options') { if ($PSBoundParameters.ContainsKey($flag)) { "-$flag" } })
            if ($notWith) { Stop-GodotCi "-Flow names its own scene and waits in its own steps; $($notWith -join ', ') cannot be used with it" 'invalid-arguments' }
            $flows = @(Resolve-ShotFlows $info $Flow -ForceResolution:$ForceResolution -RequireResolution:$RequireResolution)
            # What a flow opens is often the interface itself.
            if (-not $PSBoundParameters.ContainsKey('HideGroup')) { $HideGroup = @('none') }
        }
        if ($Options) {
            $notWith = @(foreach ($flag in 'Baseline', 'MaxChangedPercent', 'Locale', 'Pseudo') { if ($PSBoundParameters.ContainsKey($flag)) { "-$flag" } })
            if ($notWith) { Stop-GodotCi "-Options compares the options with each other; $($notWith -join ', ') cannot be used with it" 'invalid-arguments' }
            $optionsPlan = Resolve-ShotOptions -Options $Options -Scene $Scene -GameArgs $GameArgs
            $shotExpect = @(if ($PSBoundParameters.ContainsKey('Expect')) { ConvertFrom-ShotExpect $Expect $optionsPlan.Name @($optionsPlan.Options | ForEach-Object { $_.Value }) })
            Invoke-Setup; Invoke-Build
            Invoke-ShotOptions -Info $info -Options $Options -Scene $Scene -Frames $Frames -Resolution $Resolution -GameArgs $GameArgs -ColorVision $ColorVision -HideGroup $HideGroup -Wait $Wait -ForceResolution:$ForceResolution `
                -MaxOffPalettePercent $MaxOffPalettePercent -PaletteTolerance $(if ($PSBoundParameters.ContainsKey('PaletteTolerance')) { $PaletteTolerance } else { -1 }) -Palette $Palette `
                -OutputDir $commandResultsDir -GpuValidation:$GpuValidation -RequireResolution:$RequireResolution -NameBySize:$NameBySize `
                -MinOptionDifference $MinOptionDifference -RampTolerance $RampTolerance -MinSubjectPercent $MinSubjectPercent -Expect $shotExpect
            break
        }
        $shotExpect = @(if ($PSBoundParameters.ContainsKey('Expect')) { ConvertFrom-ShotExpect $Expect })
        Invoke-Setup; Invoke-Build
        Invoke-Shot -Info $info -Expect $shotExpect -Scene $Scene -Flow $flows -Frames $Frames -Resolution $Resolution -GameArgs $GameArgs -HideGroup $HideGroup -Wait $Wait -ForceResolution:$ForceResolution -Baseline $Baseline -MaxChangedPercent $MaxChangedPercent -Locale $Locale -Pseudo:$Pseudo -ColorVision $ColorVision `
            -MaxOffPalettePercent $MaxOffPalettePercent -PaletteTolerance $(if ($PSBoundParameters.ContainsKey('PaletteTolerance')) { $PaletteTolerance } else { -1 }) -Palette $Palette -OutputDir $commandResultsDir -GpuValidation:$GpuValidation -RequireResolution:$RequireResolution -NameBySize:$NameBySize
    }
    'deck' {
        Invoke-Setup; Invoke-Build
        Invoke-Deck -Info $info -Scene $Scene -Seconds $Seconds -Warmup $Warmup -Frames $Frames -BudgetMs $BudgetMs -MaxDrawCalls $MaxDrawCalls `
            -MaxLoadMs $MaxLoadMs -GameArgs $GameArgs -Locale $Locale -Pseudo:$Pseudo -GpuValidation:$GpuValidation -ResultsDir $commandResultsDir `
            -MaxAllocBytesPerFrame $MaxAllocBytesPerFrame
    }
    'soak' {
        Invoke-Setup; Invoke-Build
        Invoke-Soak -Info $info -Clients $Clients -Seconds $Seconds -Warmup $Warmup -GameArgs $GameArgs -MaxGrowthMbPerHour $MaxGrowthMbPerHour -JunkPps $JunkPps -PlayersPerClient $PlayersPerClient -MaxMetricGrowth $MaxMetricGrowth `
            -StopGraceSeconds $StopGraceSeconds -RequireCleanStop:$RequireCleanStop -StopByFile:$StopByFile -ResultsDir $commandResultsDir
    }
    'sfx' {
        Invoke-Sfx -Info $info -Sound $Sound -Count $Count -Seed $Seed -Vary $Vary -Amount $Amount -PeakDb $PeakDb `
            -OutputDir ([System.IO.Path]::GetFullPath($(if ($PSBoundParameters.ContainsKey('Output')) { $Output } else { Join-Path $info.ProjectDir 'sounds/sfx' })))
    }
    'playtest' {
        Invoke-Playtest -Info $info -Cell $HotspotCell -SchemaFile $Schema -SessionsDir $(if ($Sessions) { $Sessions } else { Join-Path $info.ProjectDir 'playtests/sessions' }) `
            -ResultsDir $(if ($PSBoundParameters.ContainsKey('Results')) { $Results } else { 'playtest-results' })
    }
    'credits' {
        Invoke-Setup
        Invoke-Credits -Info $info -OutputDir $(if ($PSBoundParameters.ContainsKey('Output')) { $Output } else { $info.ProjectDir })
    }
    'audio' {
        if ($Mix) { Invoke-Setup; Invoke-Build }
        Invoke-Audio -Info $info -TargetLufs $TargetLufs -MaxOnsetMs $MaxOnsetMs -Mix:$Mix -Seconds $(if ($PSBoundParameters.ContainsKey('Seconds')) { $Seconds } else { 60 }) `
            -Scene ($scenes -join ',') -GameArgs $GameArgs -ResultsDir $commandResultsDir -SoundSet $SoundSet -Baseline $Baseline
    }
}
Add-RunHistory $true ''
if ($Command -eq 'test' -or ($Command -eq 'export' -and $Run)) { $null = Start-PlanPhaseAfterRun $info }
Write-JsonResult
# Succeeded: say so, rather than leave the exit code of the last program the run called (git, dotnet) to the caller.
exit 0
} finally { Exit-ResultsLock; Remove-TempScripts }
