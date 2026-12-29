# Help

What `hyperdot.ps1 help` and the `/kit` skill show: a Markdown page with a table each for the commands, skills and
subagents, the skills in groups (written to `.godot/kit-help.md` of the game, a folder no repository tracks, so `help` changes nothing the game commits; `init` writes no copy of it into the game), and a short
page for one of them (`hyperdot.ps1 help shot`, `/kit shot`). This file is the only source of that text. Each entry is a `###`
heading with the name, one line saying what it does, then its page. A skill's or subagent's page also gets the "when to
use it" line of its own file. `tests/Test-Help.ps1` fails when a command, skill or subagent has no entry here, or an entry
names one that does not exist. Every parameter: [reference.md](reference.md); every JSON field: [json.md](json.md). The help page ends its header with
where the docs are: the kit's `docs/`, which matches the version a game uses, and the website's Markdown copies, indexed
in `llms.txt` ([site.md](site.md)), which describe the latest.

## Commands

### test
Build, then run every test runner the project has; fails on a failing test, zero tests or an engine error.

    hyperdot.ps1 test -Json -Quiet [-Runners gut,flows|content|none] [-Filter <name>] [-Retry 1] [-MinCoverage 60] [-FixedFps 60] [-PlantBugs 10]

The default command. Runners are detected (validate, architecture, dotnet, gdunit4, godottest, gut, flows, smoke, l10n,
and juice, playthrough, data, textsize, layout, placement, art when their .json file exists). Failures carry file, line and message;
the full log is in test-results/hyperdot.log. Done means a fresh full run with "ok": true.
-Runners content runs every detected runner except the game's own tests (dotnet, gdunit4, godottest, gut): enough, for the
Stop hook, after a change to scenes and resources only, when each one embeds no script, has no resource with a script, is no autoload and changes no signal connection, node script or method track (compared with what the last full run tested).
-FixedFps 60 (the game's physics tick rate) runs smoke and the gdUnit4 tests at fixed game time, as fast as the CPU allows:
tests that wait for physics ticks stop waiting for the wall clock. Audio, the network and .NET timers still run on real time.
-PlantBugs 10 checks the tests themselves: after a green run it plants 10 bugs, each on its own in a throwaway copy, in the lines
changed on this branch (-PlantIn all: anywhere), and lists in plantedBugs.missed[] those no GUT or plain .NET test notices.

### build
Install Godot if needed, add GUT when there are GUT tests, compile the C# and import the project; no tests.

    hyperdot.ps1 build -Json -Quiet

A C# compile error comes back as diagnostics[] (file, line, code); an engine error as engineErrors[].

### export
Build, then export presets; -Run also launches each build this machine can run and fails on errors.

    hyperdot.ps1 export -Json -Quiet [-Preset Windows] [-Run] [-DebugBuild] [-GameVersion auto] [-Browser chromium,firefox]

Web presets open in real browsers through Playwright. -GameVersion puts a version (a tag, or auto from git) into the
build for this export only. -DebugBuild makes debug builds; on Android one needs no release keystore.

### setup
Install the Godot version the project needs (and .NET for C#) into ~/.hyperdot; nothing else.

    hyperdot.ps1 setup [-Templates] [-GodotVersion 4.7.2]

GODOT_BIN points the kit at a Godot of your own instead.

### detect
Print what the kit found: project, Godot version, solution, test runners, export presets. Changes nothing.

    hyperdot.ps1 detect -Json [-GitHubOutput]

### doctor
Check the machine and the project; each problem comes with a fix.

    hyperdot.ps1 doctor -Json [-ReportIssue] [-TimeoutSec 120]

Covers tools, solution_directory, tests in release builds, GUT files, add-ons and GDExtensions, store art, Steam,
Web and Android presets, the repository, and agent instructions that name flags or files that do not exist, and kit skills copied into the game that the enabled plugin also lists. Run it
after changing a csproj, project.godot or export presets. It also warns about files the kit wrote that are not
committed (`AGENTS.md`, `.claude/settings.json` and the like); -ReportIssue shows the issue it would file in the kit's
repository about them and creates it with gh only after a yes.
-TimeoutSec (default 120; 0 turns it off) bounds what can wait on something else: git, GODOT_BIN --version, dotnet, the scans of a large project. One such
call may take a quarter of it, so a hung git or Godot leaves time for the other checks. `partial` and a WARN list what was not checked and why.

### init
Wire the kit into a game: a starter test, a CI workflow pinned at @v1, .gitignore lines and export exclusions.

    hyperdot.ps1 init [-Agents [-CopySkills] [-PluginSource github|local]] [-Mcp godot-mcp] [-McpDiagnostics] [-McpAseprite <path>] [-Promo] [-Simulation <folders>] [-SceneMerge]

-Agents adds AGENTS.md, CLAUDE.md and docs/kit-notes.md, and enables the kit as a Claude Code plugin in .claude/settings.json, which supplies the skills, the subagents and the hooks: nothing is copied into the game. The plugin comes from GitHub by default; -PluginSource local registers this kit's folder instead. -CopySkills copies the skills and subagents instead, for a host that loads no plugins, and refuses a game that already enables the plugin. -Plugin is the same as -Agents.
-SceneMerge lets gdmerge (a program you install) merge the scenes and resources git cannot, for a game several agents or people change at once; a result that lost a node's parent is a conflict. Once per clone; off by default.
-Simulation sim,../src/Core/Sim makes calls that differ between runs or machines (the clock, global random generators, per-process hashes, Math.Sin) build errors in the C# of those folders only, for replays, rollback and lockstep; folders inside the project also join "simulation" in architecture.json.
-Promo adds .github/workflows/hyperdot-promo.yml, the weekly marketing brief (see promo), and docs/promo.json with AI drafts off; it is off by default.
It never overwrites a file and is safe to run again.

### plan
The game's plan from concept to post-launch: the current phase, its gates, tasks and what to do next.

    hyperdot.ps1 plan -Json
    hyperdot.ps1 plan -Do init [-Profile jam] | done -Id <gate> | reopen -Id <gate> | add -Title <text> [-Feature F3]
    hyperdot.ps1 plan -Do move -Id <task>[,<task>...] -Column doing | remove -Id <task> | link | sync -Board @me
    hyperdot.ps1 plan -Do check -Id <task or milestone> [-Checked <tree> -Verdict <answer>]

The plan is plan/plan.json; -Profile jam sizes it in days for a game jam. -Column takes a column id or the project column
it maps to ("To Do"). move refuses doing past the work-in-progress limit. sync (a GitHub Project, through the gh CLI signed in
with the project scope; -Board @me makes one) is experimental. check gives the godot-design-reviewer subagent what a finished
task changed and the design rules from before it, and keeps its answer. More: docs/plan.md.

### bench
Measure a scene's frame pacing: 1% and 0.1% lows, p99 and max frame time, hitches and the slowest places.

    hyperdot.ps1 bench -Json -Quiet [-Scene res://levels/Boss.tscn] [-Seconds 30] [-BudgetMs 16.7] [-Headless]
    hyperdot.ps1 bench -Json -Quiet -Sweep particles=100,1000,10000 [-BudgetMs 16.7]
    hyperdot.ps1 bench -Json -Quiet -Sweep hair=0,16 -Rounds 5 -Expect hair=sweep

Needs a display unless -Headless (CPU only). Fails with bench-over-budget when p99 is above -BudgetMs. Rows go to
bench-results/bench.csv under -Label. -Sweep runs once per value with --<name>=<value> and returns p99 against the
value (sweep.rows); a value over a budget is marked, not failed. -Rounds N repeats the sweep in alternating order and
says whether each value differs from the first by more than its rounds vary (vsFirst.withinNoise; 4 rounds or more for
a verdict). -Expect <group>=<n> (or monitor:<name>=<n>) fails with bench-subject-missing when fewer than n were drawn in
95% of samples; =sweep expects exactly each run's value (a monitor reads words such as low,high as 0, 1), and a
-Sweep without one warns that nothing shows the game read the flag (sweep.flagCheck). A C# game that registers hyperdot/allocated_bytes gets
bench.allocations (bytes per frame, frames allocating); -MaxAllocBytesPerFrame 0 fails with bench-over-allocations
when any frame allocates on the main thread. Every run splits the frame by system (systemsMs), reports the warm-up and
the shader pipelines compiled in the measured run (first-use hitches); -GpuProfile adds each render pass's GPU time.

### shot
Save real screenshots of scenes at a resolution, and compare them with earlier ones.

    hyperdot.ps1 shot -Json -Quiet -Scene res://ui/Menu.tscn -Resolution 1920x1080 [-Baseline <folder>] [-Locale fr,ja] [-ColorVision protan]

Needs a display. The `hud` group is hidden before each picture (`-HideGroup <group,...>`, default `hud`; `-HideGroup none` keeps it), and `-Wait <seconds>` waits that much real time after `-Frames`, for a title card or a fade (frames run uncapped under Xvfb, so they are not time). Also checks text cut off in other languages, colour-blind views, the palette in docs/STYLE.md, and the silhouettes of the `hyperdot_foreground` group (each member flat on black: its size, and which ones touch).

A project whose stretch aspect is `keep` (the default) renders at its base size with bars, whatever the window: `-Resolution 2560x1080` then returns a 1920x1080 picture and `shot` says so (a warning, naming the stretch setting); set the aspect to `expand` to judge a wide or 4:3 layout, and add `-RequireResolution` to fail with `shot-size` when a picture is not the size asked for (`/look` does); a game that sets its own window size (a settings autoload restoring a saved resolution) is named as the cause instead, with the scenes the size carried into, and `-ForceResolution` puts the size back before each picture; `doctor` warns when docs/STYLE.md lists resolutions of another shape than the base size under aspect `keep`. `-NameBySize` puts each picture's own size in its name (`main.1920x1080.png`), so the pictures of one scene at several sizes sit side by side; a `-Baseline` without the size in its names is still found. Several game flags go in one comma-joined argument: `-GameArgs "--stage=x,--seed=1"`; separate tokens give `invalid-arguments`.

`-Flow res://test/flows/options.flow.json` plays a flow (`ui-flows`) and saves a picture at each of its `{ "shot": "<name>" }` steps as `<name>.png`: an open panel, a moment, a level launched from a gym. When a step fails, the last picture is the screen at that moment (`test-flows-options.failed.png`) and the run fails with `shot-flow-failed`; a flow without such a step gets one picture at its end. Everything stays visible unless `-HideGroup` is given, and settings saved in the real `user://` folder do not reach the flow.

`-Options floor=current,a,b` shoots the scene once per value with `--floor=<value>` added to its game flags (`-Options scenes` takes each `-Scene` as one option) and checks the versions of the asset in the `hyperdot_subject` group against each other: on the palette, inside its group's ramp in docs/STYLE.md, big enough to judge, and not alike (`-MinOptionDifference`, `-RampTolerance`, `-MinSubjectPercent`). Only when every option passes does it write one labelled sheet of them side by side (`options.sheet`); `/look` uses it for options.

`-Expect monitor:<name>=<number>` checks that the game acted on a flag: a Performance monitor it registers must read that number as each picture is taken (`-GameArgs '--seed=7' -Expect monitor:procgen/seed=7`; `=option` with `-Options`), else `shot-expect-unmet`.

With `-Baseline`, each shot's `compare.bands` counts pixels at full resolution by how far they moved. `shot-tolerances.json` in the baseline folder gives each picture (or renderer, or device) its own allowance with a reason; with it, a picture no rule covers may have no pixel 3 or more off, and one over its allowance fails with `shot-changed` (docs/shot-tolerances.md). Make the baselines with one run that has `-Output <folder>` and no `-Baseline`: with that file or `-MaxChangedPercent`, a run where no picture has a baseline fails with `shot-no-baseline`, and a new picture beside compared ones is a warning.

### status
Everything computable about where the game is, in one read-only pass: GDD features, tagged tests, plan, runs, git.

    hyperdot.ps1 status -Json [-TimeoutSec 120]
    hyperdot.ps1 status -Handoff godot-verifier -Checked <what> -Verdict <answer>
    hyperdot.ps1 status -SaveStructure

suggestedCommands[] says which commands are due and why (when to run what: docs/workflow.md). /game judges what it returns. -Handoff records one subagent handoff in .godot/hyperdot-handoffs.jsonl (the newest 200
are kept); status returns the newest as handoffs[].
-SaveStructure saves the code's structure (architecture findings per rule, oversized functions) in plan/structure.json, to commit; from then on status names what
got worse since, with the files. Save it when a phase or milestone ends.
-TimeoutSec (status, plan and doctor; default 120 for status, doctor and a plain plan, none for plan -Do sync|move|...; 0 turns it off) bounds what can wait on
something outside the script: git, a GitHub call, a long folder walk. When it runs out status and plan still return what they gathered, `partial` lists
the steps skipped and what each waited for (an editor holding git, a slow folder), and the text output starts with PARTIAL. A GitHub call of
plan -Do sync that outlives it stops the command with `command-timeout`, naming the call.

### audio
Loudness and true peak of the game's sound files by category; -Mix also records and judges the game's own mix.

    hyperdot.ps1 audio -Json [-Mix -Seconds 60 -TargetLufs -18]

Needs ffmpeg; -Mix needs a display. -24 LUFS for PC and console, -18 for phones and handhelds.

### clip
Record a scene as a short MP4 and GIF, for a post, a trailer or the weekly marketing brief.

    hyperdot.ps1 clip [-Scene res://levels/storm.tscn] [-Seconds 5] [-Skip 2] [-GameArgs '--seed=3'] [-Label storm] -Json

Godot's Movie Maker plays the scene at a fixed 30 fps, so a slow machine drops no frame; ffmpeg makes an H.264 MP4 and a
480-wide GIF in clips/. Needs a display (Xvfb on Linux) and ffmpeg; -Seconds is 1 to 30. -Skip leaves out a fade-in. Read the
warnings: on Linux it draws with the Compatibility renderer unless -Renderer project, and a black or frozen clip is named.

### palette
Write the Palette table of docs/STYLE.md as palette files for art tools and as code.

    hyperdot.ps1 palette -Json [-Output style/palette]

One .gpl (GIMP, Aseprite) and one .hex (Lospec) per palette group, palette.gd (class_name Palette, one inner class per
group, a constant per colour: Palette.Area1.DARK) and, in a C# project, Palette.cs (Palette.Area1.Dark). A group named
like a Godot class or one of the game's (Sky, Enemy) becomes SkyColours. Unchanged files are left as they are; a file
edited by hand since the kit wrote it is reported, not overwritten; the files of a group that left the table are removed.
-Output is relative to the current folder; the default is style/palette in the project. No Godot needed.

### soak
Run one headless server and several headless clients together; fails on crashes, errors and memory leaks.

    hyperdot.ps1 soak -Json -Clients 8 -Seconds 600 [-MaxGrowthMbPerHour 50] [-MaxMetricGrowth managed_heap_after_gc_mb=5] [-RequireCleanStop [-StopByFile]]

Each [soak] metric the game prints is also tracked over time: its growth per hour is reported, and -MaxMetricGrowth fails one that climbs.
A GDScript game starts its bot from ci/godot/templates/soak/soak_bot.gd. GDScript cannot catch SIGTERM, so its server is stopped with -StopByFile.

### credits
Write CREDITS.md, credits.json and THIRD-PARTY-NOTICES.txt from assets.json; fails when an entry lacks the credit or notice its licence needs, warns about asset files with no entry.

    hyperdot.ps1 credits -Json

### sfx
Make placeholder sound effects from a seed (bfxr2's synth), as WAV and .bfxr files.

    hyperdot.ps1 sfx -Sound jump,coin,hit [-Count 3] [-Seed 7] [-Vary <file.bfxr>]

Sounds go to sounds/sfx in the project unless -Output says otherwise.

### playtest
Read a folder of playtest telemetry: per-level counts and medians, and PNG heat maps of stalls and deaths.

    hyperdot.ps1 playtest -Json [-Sessions playtests/sessions] [-Schema events.json]

No Godot needed. The event schema is ci/godot/templates/playtest-events.json; -Schema reads the game's own (rooms,
rounds, votes) and adds per event its count, label shares and medians.

### deck
The Steam Deck check in one run at 1280x800: text size, layout, a screenshot and bench with a 30 fps budget, one verdict.

    hyperdot.ps1 deck -Json [-Scene res://levels/Boss.tscn] [-BudgetMs 33.3] [-MaxDrawCalls 2000] [-MaxLoadMs 3000] [-MaxAllocBytesPerFrame 0]

Every part runs even when one fails; the run fails with deck-failed, and deck.parts gives each part's own code. bench runs on every -Scene, and a window that is not 1280x800 fails. Needs
a display. bench measures this machine at the Deck's resolution, not a Deck's speed.
deck.framePacing warns when the project's frame cap does not divide a Deck display's rate (60 on the OLED's 90 Hz alternates between
90 and 45): Steam's store page now shows each tested game's average frame rate on a Deck, with a histogram.
### telemetry
One view of the run history the kit already keeps: per command the runs, pass rate and mean, median and p95 duration, and for test the slowest runners, the tests that fail most and the flaky ones.

    hyperdot.ps1 telemetry [<command>] [-Last 50] -Json

Reads .godot/hyperdot-history.jsonl and writes nothing. -Last is how many of each command's newest runs to read; a
command name narrows it. With fewer than 3 passing runs a duration is null and insufficient is true, never a guess. A
test is flaky when it failed and passed at the same commit, or passed only on a -Retry. Needs no Godot.

### brief
The structured start of a new game: the user's own description, then the questions it leaves open from a fixed bank, then a draft GDD.

    hyperdot.ps1 brief [-Do start|answer|gdd] [-TextFile <file>] [-Id <question>] [-Value <answer>] [-Quote <sentence>] -Json

Needs no Godot project. An answer comes from the description only with -Quote, the sentence that states it, word for word;
every other answer comes from asking the question as written. brief -Json lists the next questions in a fixed order;
-Do gdd writes docs/GDD.md (draft) and docs/STYLE.md once all are answered. The /new-game skill runs it.

### calendar
Steam's sales and fests, itch.io jams, Epic giveaways and comparable games' prices (LootRadar), set against plan.json's release and its discounts.

    hyperdot.ps1 calendar [-Source steam,itch,epic,lootradar] [-Days 365] [-Comparable <slug>,<slug>] [-Offline] -Json

Reads the stores' pages at run time and caches them in .godot/hyperdot-calendar for 6 hours; -Offline reads only the cache.
With release.date in plan.json it says which seasonal sales the game can join (released 30 days before they start),
checks release.nextFest against the editions Valve lists and the planned discounts against Steam's rules, and names the
last Next Fest before release. Writes calendar-results/calendar.ics. A source that fails is a warning; all of them
failing is calendar-unavailable. Needs no Godot; the /calendar skill reads the result.

### promo
The weekly marketing brief: an issue with the player-facing changes in a build whose tests passed, a checklist and drafts to post.

    hyperdot.ps1 promo [-DryRun] -Json
    hyperdot.ps1 promo -Do clips -Id <issue> -Results clips -Json

Reads Marketing: trailers (Marketing-Priority, Marketing-Visual) since the last mkt/N tag, or the last 7 days, from commits and
squash-merged pull requests' descriptions. Ships what is in the newest main-line commit whose kit check passed (or its pull
request's head did); newer changes wait. Opens an issue labelled marketing-brief carrying last week's unticked tasks, tags
mkt/N at the green commit, then closes last week's. Lists the next 4 weeks' Steam fests and plan.json release deadlines,
with a task for each one to act on. Nothing shipped: nothing written, unless a date is due within 7 days, which opens a short
dates-only brief with no tag. -DryRun writes the job summary only.
Settings in docs/promo.json ("ai": true rewords the drafts with GitHub Models). Runs weekly from the workflow init -Promo adds;
with its clips input on, a change with a Marketing-Scene: trailer is recorded with clip and promo -Do clips comments on the
brief with the clips (a 14-day artifact).

### help
List every command, skill and subagent in one line each, or show the page of one.

    hyperdot.ps1 help [<name>] [-Json]

Needs no project and no Godot. In Claude Code, /kit and /kit <name> print the same.

## Skills

### new-game
Start a new game from an idea: describe it, answer the kit's questions, get a draft GDD and style guide.

### game
Where the game stands and what next: features marked with evidence, a short design and architecture review, the plan and its GitHub Project; in production, the current milestone first.

### requests
Many requests in one message: numbered, every unclear one asked in one round before any code, each proved on its own, one report row per item.

### kit
List Hyperdot's commands, skills and subagents, or show the page of one.

### look
Write a style guide and critique screenshots against it; before and after choices for a visual change; options for one
asset (a floor, a material), built from the project's own textures and the area's ramp and shown only once the checks and
the verifier pass them (look/options.md).

### listen
Choose a sound direction by ear: the same play recorded per direction, at matched loudness, one question, the choice logged in STYLE.md.

### retro
Turn a work session's mistakes and the game's kit notes into lessons and kit pull requests, with evidence and approval.

### weekly-review
The week's written review: done, health, phase, risks, next week's tasks and proposed kit changes.

### kit-review
The monthly review of the kit: which parts cost the most or help the least, filed as at most three issues (cuts or changes) in the kit's repository; it changes nothing locally.

### godot-test-loop
What to test by kind of change and phase (behaviour, tuning, content, looks); test first for behaviour: a failing test, the change, then the whole suite; choosing and pinning test frameworks.

### verify-before-done
Run the full suite and read the JSON before saying a change is done, fixed or passing.

### ui-flows
UI and scene behaviour as flow files (.flow.json) that the flows runner plays headless, and `shot -Flow` pictures.

### godot-diagnose
Find the cause of a failing build, import, export or test run from the kit's JSON and log.

### godot-pitfalls
Known ways a Godot project works in the editor but fails in CI, exports or release builds.

### automation-hooks
Command-line flags, bots that play the game, recorded runs replayed in CI, balance runs.

### godot-editor-bridge
Inspect and change the live editor or a running game through an editor MCP server.

### debug-tools
Cheats, a debug console, overlays, logging and capture, kept out of the shipped build.

### game-plan
Start a game or a jam entry: phases, gates, scope, milestones, risks and budget.

### game-design
What the game and each feature should be, which kind of fun they serve, and what to cut.

### game-playtest
Prepare, run and read playtests, and decide what to change.

### progression
Loot, levels, currencies, unlocks, difficulty tuning and content after launch.

### narrative
Story, characters, quests, dialogue and barks, kept consistent.

### patterns
Structure a game or system: rules and state apart from visuals, and the patterns Godot already has.

### math
Rotations, angles, bounces, jump arcs, easing and frame-rate-independent smoothing.

### algorithms
Pathfinding for crowds, regions, dependency order, stable sorts, suggestions and puzzle solvers.

### procgen
Generated levels, maps, loot and text, and plants scattered by biome, with a seed stream per generator.

### world
A world bigger than one scene: chunks streamed on a thread, a floating origin, data layers, GridMap pieces, roads along curves.

### game-ai
Enemies and companions that decide, perceive and move: state machines, behaviour trees, utility AI, steering.

### game-data
Game data as Resources, JSON or CSV tables, checked by the data runner.

### saves
Saving progress and settings, versioned formats, cloud sync and recovery.

### input
Keyboard, mouse and controller input, rebinding, prompts and forgiving timing.

### xr
Headset games in Godot's OpenXR: the player's body, locomotion and comfort, hands, throwing, one-controller play, passthrough.

### determinism
The same state from the same inputs, for replays, rewind, rollback and lockstep.

### physics
Which physics engine runs, rigid bodies that sleep and do not tunnel, cars that stay on their wheels, capped debris and destruction, cloth, and one table for impact effects.

### godot-addons
Choose, install, update or remove add-ons and GDExtensions, and call them from C#.

### llm
A language model inside the game: NPC dialogue, narrators, generated content, free text.

### game-juice
Feedback for every action within 100 ms, checked by the juice runner; attack cancel windows as data, and which tween easing reads as what.

### camera
Follow, orbit and side-scrolling cameras that do not clip, jerk or make players sick.

### animation
Animation states, blending, root motion, IK and feet on slopes, ragdolls, spring-bone hair, blend shapes, and reward callouts that read at a glance.

### godot-shaders-vfx
Shaders, particles, decals, water that things float on, grass and trees in the wind, terrain layers, tonemapping, exposure, anti-aliasing, dynamic resolution, screen effects and quality settings.

### materials
StandardMaterial3D values that look real, textures imported for their slot, decals, and shader recipes for wet, worn, snowy and layered surfaces.

### lighting
Global illumination by renderer, sun, sky, fog, god rays, clouds, weather and one wind, light units, area lights, time of day, shadows, ambient occlusion, reflections, and what replaces ray tracing.

### asset-pipeline
Bringing in textures, pixel art, models and fonts, far-away and repeated 3D geometry (HLOD, impostors, MultiMesh scattering, modular kits, culling), and crediting others' assets.

### game-audio
Music, effects, voices, volume settings, adaptive music, sound in space (distance, Doppler, rooms, footsteps, ambience) and loudness.

### ui-accessibility
Menus, HUD and settings that work at any resolution, with a gamepad alone, a screen reader or colour blindness.

### typography
Which fonts, how many, and how far apart: roles, line spacing and length, capitals, tabular figures, pixel fonts, quotes, dashes and ellipses.

### localization
Translations, plurals, right-to-left and CJK text, and text that does not fit.

### performance
Stutters, hitches and frame drops: measure with bench, then fix. Also the frame budget by system, GPU passes, draw-call
batching and the shader baker (rendering.md).

### multiplayer
Netcode models, prediction, interpolation and lag compensation; turn-based games in rooms over WebSocket (rooms.md), with
ci/godot/templates/netsim/lag_proxy.gd to test them on a slow link; lost taps, corrections and effects (prediction.md).

### servers
Dedicated servers and matchmaking: health checks, join tokens, floods, moderation.

### anti-cheat
Protect leaderboards, economies and ranked play; hide player IPs.

### game-telemetry
Crash reports, analytics, consent and data requests.

### modding
Player-made mods, levels and skins: packs at run time, Steam Workshop, mod.io.

### godot-export-release
Export, launch and release from the command line or GitHub Actions: versions, signing, store uploads.

### release-readiness
Whether a release, demo or Early Access build is ready to ship.

### mobile-web
Phones, tablets and browsers: touch, safe areas, Android and iOS exports, web builds.

### steam
Steamworks: achievements, stats, cloud saves, DLC, demos, depots and branches.

### store-page
Store pages: capsule art, screenshots, trailer, tags, Next Fest, press and marketing dates.

### calendar
Release dates, discounts, Steam Next Fest and themed fests, game jams and comparable games' prices, from the calendar command.

### legal
Age ratings, privacy policy, licences, loot boxes and agreements.

### console-cert
Console ports and certification, Steam Deck reviews and publisher quality checks.

## Skill groups

How the page `help` writes sorts the skills. One bullet per group, in the order shown; every skill is in exactly one
(`tests/Test-Help.ps1` checks). Not an entry: `help` takes no group name.

- **Session and reviews**: `new-game`, `game`, `requests`, `kit`, `look`, `listen`, `retro`, `weekly-review`, `kit-review`
- **Test and verify**: `godot-test-loop`, `verify-before-done`, `ui-flows`, `godot-diagnose`, `godot-pitfalls`, `automation-hooks`, `debug-tools`, `godot-editor-bridge`
- **Plan and design**: `game-plan`, `game-design`, `game-playtest`, `progression`, `narrative`
- **Code and systems**: `patterns`, `math`, `algorithms`, `procgen`, `world`, `game-ai`, `game-data`, `saves`, `input`, `xr`, `determinism`, `physics`, `godot-addons`, `llm`
- **Look and feel**: `game-juice`, `camera`, `animation`, `godot-shaders-vfx`, `materials`, `lighting`, `asset-pipeline`, `game-audio`, `ui-accessibility`, `typography`, `localization`
- **Performance and online**: `performance`, `multiplayer`, `servers`, `anti-cheat`, `game-telemetry`, `modding`
- **Ship and sell**: `godot-export-release`, `release-readiness`, `mobile-web`, `steam`, `store-page`, `calendar`, `legal`, `console-cert`

## Subagents

### godot-verifier
Runs the slow or verbose checks (screenshots, benchmarks, exported builds, a full test run) and returns a short verdict.

In options mode (/look options) it judges each option against the user's traits and answers SHOW or DO NOT SHOW. It records
each handoff with status -Handoff; the Stop hook blocks a reply that presents pictures it failed. Ask for it by name: "have godot-verifier check the menu at 1280x800".

### godot-architect
Compares designs for a new system, autoload or scene dependency and records the decision for you to accept.

It writes docs/decisions/NNNN-title.md with Status: Proposed, the autoloads it allows and what keeps it, keeps docs/ARCHITECTURE.md (autoloads, scene tree, signals,
data, save version, minimum spec, open questions) and records the handoff with status -Handoff.

### godot-design-reviewer
Judges a finished task's change against the game's design: pillars, rejected ideas, won't features, what is out of scope, accepted decisions.

Give it a task id (or a milestone, M2) and nothing else: "have godot-design-reviewer check t3". It works out the change and the
rules as they were before it, answers KEPT, BROKEN or NOT RUN with file and line, and keeps the answer on the task in plan.json.
It blocks nothing: you decide whether the work or the design changes. In 40 trial runs on small, plain changes (Sonnet, 2026-12-28) it found all 20 planted breaks and raised 1 false alarm in 20 ordinary changes; on real tasks it is not measured.
