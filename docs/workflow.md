# Which command, when

The kit has many commands and no fixed order. This page says when to run each one, and in which combinations.
`status` answers the same question for your game right now: it lists `suggestedCommands` with a reason each
(`hyperdot.ps1 status`, "Run next:" lines in the text, `suggestedCommands[]` in `-Json`; [json.md](json.md)).
Both read one table, [`ci/godot/workflow.json`](../ci/godot/workflow.json), and `Test-Workflow.ps1` holds this page to it.

## By moment

| When | Run | Why |
|---|---|---|
| After every change | `test` | Builds and runs every runner the project has. Done means a fresh full run with ok: true. |
| After changing only levels, props or looks | `test -Runners content` | Every check but the game's own tests. The Stop hook accepts it when only scenes and resources changed and each one embeds no script, has no resource with a script, is no autoload and changes no signal connection, node script or method track (compared with what the last full run tested). It saves most on edits inside existing levels: a new level with a root script or a connection, a renamed level, or a re-save that rewrites script lines still needs the full run. Groups, unique names and exported values are not read: the content checks and the next full run cover them. |
| After editing project.godot, a csproj, export presets or an add-on | `doctor` | Finds setup mistakes that break CI or ship a broken build. |
| After a UI, scene or text change | `shot` | Real screenshots, text cut off in other languages, colour-blind views, the palette. |
| After a sound change | `audio` | Loudness of each sound and of the mix. |
| Before opening a pull request | `test` and `doctor` | The CI workflow runs the same two. |
| At the end of a milestone | `export -Run`, `bench`, `playtest` | A build that starts, frame times and draw calls, then heat maps from play sessions. |
| Before an alpha or beta, and for a Steam Deck or server game | `deck`, `soak` | The Deck check at 1280x800, and memory over a long session. |
| Before a release | `doctor`, `credits`, `export` | Store art and Steam files, the credits file, a versioned build. |
| When the release date or a planned discount changes, and every two weeks from the vertical slice | `calendar` | Steam's sales and fests, Next Fest and jams against the release, and the discounts against Steam's rules. |
| Once a week | `status`, `plan`, `telemetry` | Where the game stands, the next gates, and how the kit's own runs are going. |

## By phase

Each phase adds commands to the ones before it ([plan.md](plan.md) has the gates).

| Phase | Add |
|---|---|
| Concept, prototype | `plan`, `test`, `doctor` |
| Vertical slice | `export -Run`, `shot`, `calendar` |
| Production | `bench`, `audio`, `playtest` |
| Alpha and beta | `deck`, `soak`, `shot -Locale`, `shot -ColorVision` |
| Launch | `credits`, and the store and Steam checks in `doctor` |

A game jam plan has five phases (loop, build, ship, after); they map to the same stages, so the same list applies.

## What to test, by change and stage

`test` runs everything; what you *write* tests for depends on the change and the stage (`stages` in
[`ci/godot/workflow.json`](../ci/godot/workflow.json): 0-1 is concept, prototype, jam-concept and jam-loop). A game
without a plan, or with a phase not in `stages`, follows the stage 2 column.

| Change | Stage 0-1 | Stage 2 on |
|---|---|---|
| Behaviour (a mechanic, AI, saves, the economy) | Tests for pure logic and rules that will not change; the rest rides on `validate`, `smoke` and `flows` | Test first |
| Tuning (speeds, timings, windows) | No test; exported values tuned in the editor | No test that copies the number; a deliberate balance rule is tested, reading the value from the code |
| Content (levels, props, layout) | No test per level; `test -Runners content` | The same, plus `playthrough` once a bot exists |
| Looks (palette, lighting, UI style) | `art` (with `art.json`) | `art`, and screenshot baselines once the look is settled |

`test -Runners content` is enough only when `.tscn`/`.tres` files alone changed and none of them changes a script or its
wiring (the Stop hook's rule); a look that touches a shader, a `.json` palette or a script needs the full run. A fixed bug
gets its regression test at every stage. A prototype's mechanics that survive the PROCEED verdict get their tests first in
the vertical slice. The rule decides what gets written, never what may fail: a red test is still fixed, not skipped. The
`godot-test-loop` skill has the details.

## Combinations

- **`test` first.** A red `test` makes every other result noise; fix it, then run the rest.
- **`doctor` before `export`.** It names a missing preset, template or icon in seconds; an export finds it after the build.
- **`bench`, `shot` and `audio -Mix` need a display** (a headless Linux box needs Xvfb; see [usage.md](usage.md)). `test`, `doctor`, `plan`, `status` and `credits` do not.
- **`calendar` reads the network** (Valve's, itch.io's, Epic's and LootRadar's pages, each cached 6 hours); `-Offline` reads only the cache.
- **One change, two commands:** a scene edit is `test` then `shot`; a csproj or preset edit is `doctor` then `test`.
- **A milestone is a bundle:** `test`, `doctor`, `export -Run`, `bench`, `status`. `status` last, so it reads the runs you just made. Then
  `status -SaveStructure`, once you have read what it says got worse.

## What `status` suggests

A rule fires when a command's last run (`.godot/hyperdot-history.jsonl`) is missing, failed, older than the files it covers
(for example a `.tscn` edited after the last `shot`), or older than a set number of days (`bench` after two weeks in alpha, `export` after 30 days at launch).
Rules for a later phase wait until the plan reaches it; without a plan only the rules that apply to every phase run.
A rule's `exceptPhases` (phase-id wildcards) skips it in those phases: `calendar` is not suggested to a jam plan (`jam-*`).
A rule may name a skill instead of a command (`"skill": "look"`, printed as `/look`): `runner-warnings` fires when the latest
`test` run's runner (`"runner": "art"`) reported warnings, which the history keeps per runner (`runnerWarnings`).
`only-content-newer` is the same as "older than the files it covers", but only when everything that changed since the last
full test run is content by the Stop hook's rule above: `status` then suggests `test -Runners content` instead of `test`.
When it cannot tell, it suggests `test`, also where the hook would accept a content run: the last full run failed or none is
on record, or git cannot compare with the files that run tested (a game outside git). Neither reads changes in `addons/`.
Each command is suggested once, with the first reason that applies. It does not run anything.

To change a rule, edit `ci/godot/workflow.json`; the shipped plans' phases must keep a stage in it.
