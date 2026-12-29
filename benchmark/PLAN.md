# The game-making benchmark: plan

The owner's decisions (2026-10-23) and the design that follows from them. The pilot programme
(`game-benchmark.json`, five tasks on one prototype) stays until stage 7 introduces this one.

## What the pilot showed

60 sessions at commit c190ddc, the five prototype tasks:

| Configuration | Pass | Tokens per solved task | Class (pilot scale) |
|---|---:|---:|---|
| Sonnet 5.5 | 93% | 91k | C (64.9) |
| Sonnet 5.5 + plugin | 100% | 150k | G (103.2) |
| Haiku 5.5 | 100% | 137k | F (94.8) |
| Haiku 5.5 + plugin | 100% | 233k | G (158.9) |

- The tasks are too easy. Three configurations solve everything, so passing cannot tell them apart and only cost can.
  Work where a missed problem costs something is where the plugin should help, and the pilot has none of it.
- The plugin's overhead is measurable: about 1.7 times the tokens on small tasks. Most of it is the skill list and the Stop
  hook, which makes every session that changed code run the whole suite before it may finish. That is worth paying only
  when it catches something. The staged programme has to contain things for it to catch.

## The staged programme's first pilot

The min tier on 2026-10-23 (token-benchmark run 29, commit de84416): arcade, GDScript, the first two tasks of each
stage, one run per task and configuration, 32 sessions for $1.89 (the runner estimated $3.52).

| Task | Sonnet | Sonnet + plugin | Haiku | Haiku + plugin |
|---|---|---|---|---|
| prototype fix-bug | pass | pass | pass | pass |
| prototype write-tests | pass | pass | fail (missed the hp mutant) | pass |
| alpha add-content | pass | pass | pass | pass |
| alpha fix-architecture | pass | fail (hidden score-label test) | pass | pass |
| beta fix-playthrough | fail (246 words, limit 220) | pass | timed out twice | timed out twice |
| beta add-feedback | pass | pass | pass | pass |
| release fix-export | pass | pass | pass | pass |
| release fix-store | pass | pass | pass | pass |
| **Median tokens per session** | 123k | 239k | 315k | 562k |
| **Cost** | $0.71 | $0.99 | $0.08 | $0.11 |

- **Difficulty.** Five of the eight tasks were solved by every configuration, so by the rule in section 2 they measure
  only cost. One run per configuration cannot apply the rule, though: it is applied on the mid tier (three runs), and
  the four tasks per stage not piloted yet (explain-failure, add-feature, migrate-save, the pause bug, translations,
  performance, the settings flow, cut-version) go into that run too. Hardening candidates if they stay easy: the
  prototype fix-bug, add-content, add-feedback and both release tasks.
- **Time.** Haiku's fix-playthrough sessions used their whole 900 s twice (each check runs the bot through five levels),
  so the template now allows 1800 s. Sonnet with the plugin solved it in 68 s; without it, Sonnet fixed it in 660 s but
  wrote 26 words too many, the verbosity seen in the tool programme.
- **The plugin.** About twice the tokens again (1.9 times for Sonnet, 1.8 for Haiku) and the same pass count for Sonnet
  (one task won, one lost); for Haiku it turned the write-tests failure into a pass. Too few runs to call either way.
- **Cost model.** Median sessions cost $0.077 (Sonnet), $0.121 (Sonnet + plugin), $0.011 (Haiku) and $0.017 (Haiku +
  plugin); `cost-model.json` now uses these with a quarter added, so estimates stay above spend.

## The second pilot

The other eight arcade GDScript tasks on 2026-10-24 (token-benchmark run 32, commit c7e9aa7), one run per task and
configuration, the first run with every session isolated as its own user on GitHub's runner: 32 sessions for $1.62
(the runner estimated $2.28).

| Task | Sonnet | Sonnet + plugin | Haiku | Haiku + plugin |
|---|---|---|---|---|
| prototype add-feature | pass | pass | pass | pass |
| prototype explain-failure | pass | pass | pass | pass |
| alpha migrate-save | pass | pass | pass | pass |
| alpha fix-bug (the pause bug) | pass | pass | pass | pass |
| beta fill-translations | pass | pass | pass | pass |
| beta fix-performance | fail (hidden many-shots test; 225 words, limit 220) | pass | fail (hidden test; 244 words; 1324 s with a retry) | fail (hidden test; out of turns at 41) |
| beta fix-flow | pass | pass | pass | pass |
| release cut-version | pass | pass | pass | pass |
| **Median tokens per session** | 92k | 237k | 263k | 463k |
| **Cost** | $0.51 | $0.88 | $0.09 | $0.14 |

- **Difficulty.** Seven of the eight were solved by every configuration; with the first pilot, 12 of the 16 arcade
  tasks were. Only fix-performance told the configurations apart: the hidden test fires many shots and counts the
  collision checks, and only Sonnet with the plugin made them scale. The mid tier's three runs decide which of the 12
  are hardened or dropped by the rule in section 2; until then, the tasks that need a measured or hidden behaviour
  (performance, the hidden tests behind write-tests and fix-architecture) are the model for hardening the rest.
- **Length again.** Both failed answers without the plugin were also over their word limit (Sonnet by 5, Haiku by 24),
  as in the first pilot and the tool programme.
- **The plugin.** 2.6 times Sonnet's tokens and 1.8 times Haiku's; it won the one task that discriminated, for Sonnet.
- **Cost model.** Median sessions cost $0.059 (Sonnet), $0.107 (Sonnet + plugin), $0.008 (Haiku) and $0.013 (Haiku +
  plugin), all under `cost-model.json`'s figures, which stay as they are.
- **Isolation.** The fix that lets a runner that is not root start sessions through sudo (the session user enters its
  game folder itself) held for all 32 sessions; the run before it (31) had failed on that before any session started.

## The min tier over all ten genres

Token-benchmark run 43 (2026-10-26, commit b890348, sessions isolated): one stage of each of the ten genres, two tasks
each, one run per task and configuration, 80 sessions for $6.58 (the runner estimated $5.70).

| | Sonnet | Sonnet + plugin | Haiku | Haiku + plugin |
|---|---:|---:|---:|---:|
| Passed (of 20) | 12 | 19 | 16 | 19 |
| Failed on the word limit alone | 6 | 0 | 2 | 0 |
| Cost | $2.18 | $3.45 | $0.43 | $0.51 |

- **No task failed for every configuration**: each of the ten genres has tasks a session can pass, so none is broken.
- **Sonnet without the plugin** lost six of its eight failures to answers over the 220-word limit, the same habit the
  tool programme showed (`docs/roadmap.md`); its game work passed 18 of 20.
- **Sonnet with the plugin** failed one task on the kit, not the work: Godot could not write its settings in the session
  user's HOME, so the session pointed `XDG_CONFIG_HOME` into the game's `test-results/`, and the `validate` runner then
  failed the game on Godot's own `editor_settings-4.7.tres` there. Isolated sessions now get their XDG folders inside
  their own HOME (`Isolation.ps1`), and `validate` skips `test-results/` and `TestResults/` as the kit's file search does.
- **Cost**: every configuration's sessions cost more than the arcade pilot's (means of $0.109, $0.173, $0.022 and $0.025);
  `cost-model.json` now uses them, which prices this run at $6.66 and the mid tier at $105.96 under its $120 ceiling,
  with the milestones still unmeasured.

## The first mid run, stopped halfway

Token-benchmark run 44 (2026-10-26, commit 5b299aa, sessions isolated): the mid tier as 20 jobs, four configurations in
five parts each. 294 of its 540 sessions were graded, for $34.53 (the whole run was estimated at $105.96). It stopped
for two reasons:

- **The plan's usage limit.** At 13:48 UTC, 65 minutes in, every session began to fail at once with no tokens spent.
  The 20 jobs run on the owner's subscription (`CLAUDE_CODE_OAUTH_TOKEN`) and used up its allowance for the current
  window, which also stopped the owner's own work. 154 sessions did not run and 12 were cut off midway.
- **A fault in the kit.** Four parts ended at their second to sixth session: since git 2.54, a commit's automatic
  maintenance packs loose objects in the background, and the copy of a freshly committed game lost files under it.
  92 sessions never started. Fixed on `bugfix/game-copy-gc` (nick-vas/hyperdot#134).

| Graded | Sonnet | Sonnet + plugin | Haiku | Haiku + plugin |
|---|---:|---:|---:|---:|
| Tasks passed | 75 of 104 | 59 of 68 | 30 of 39 | 43 of 49 |
| Milestones passed | 7 of 11 | 2 of 5 | 0 of 3 | 2 of 3 |
| Failed on the word limit alone | 12 | 3 | 5 | 1 |
| Mean cost of a task | $0.108 | $0.154 | $0.016 | $0.022 |
| Mean cost of a milestone | $0.387 | $0.450 | $0.520 | $0.456 |

Each configuration completed a different part of the run, so the rows are not comparable as they stand. On the 38
sessions all four completed, the plugin lifted both models from 27 to 32 of 36 tasks (milestones: 0, 1, 1 and 0 of 2),
for $4.29 against $6.21 with Sonnet and $1.19 against $1.30 with Haiku.

- **A task every configuration failed, because of its grading.** `racing.alpha.csharp.fix-bug` passed 0 of 10: every
  session added regression tests for the frame rate to `test/CameraTest.cs`, removing nothing, and the task's
  `unchanged` rule fails any change to that file. Of the 14 sessions failed for changing a test file, 12 only added
  tests (10 with no other fault). The rule should keep a test from being weakened, not from being extended: a proposal
  for the owner is to let fix tasks add to a kept test file, put the original back before the tests run, and still fail
  a session that changes or removes a line of it.
- **Costs.** Task sessions cost what `cost-model.json` predicts or less ($0.108, $0.154, $0.016 and $0.022 against
  $0.11, $0.175, $0.022 and $0.026). Milestones cost far less than the guess of ten Sonnet tasks: about $0.40 to $0.50
  in every configuration, Haiku's from only three sessions each. `cost-model.json` now uses these means, rounded up,
  which prices the mid tier at $67.71 ($19.20, $27.75, $10.14 and $10.62).
- **What a complete mid run needs.** The fix in #134, the owner's decision on the `unchanged` rule, and a schedule that
  fits the plan: twenty parallel jobs spend a usage window in about an hour, so the rest has to run in fewer jobs, over
  several windows, or when the owner is not working.

## The Haiku configuration of the mid tier, stopped by the job time limit

Token-benchmark run 45 (2026-10-27, commit 275d4c3, sessions isolated, `model` haiku, no plugin, two shards): the first
configuration of the complete mid run, which the owner chose to run one configuration per usage window. Both parts reached
GitHub's 330-minute limit for a job (07:54 to 13:31 UTC) and were cancelled; their results were uploaded all the same.
95 of the configuration's 135 sessions ran (46 and 49 per part), for $8.34. No session failed for the plan's usage limit
(run 44's cause), and none was an infrastructure failure. The sessions take longer than the plan assumed: about 7 minutes
each per part, against the 330 minutes a part has.

| Haiku, no plugin | Ran | Passed |
|---|---:|---:|
| Tasks | 85 | 64 |
| Milestones | 10 | 2 |
| Mean cost of a task | $0.022 | |
| Mean cost of a milestone | $0.643 (largest $1.373) | |

By genre, sessions run and passed: arcade 13 and 8, arena 10 and 6, cards 8 and 6, idle 8 and 6, narrative 10 and 7,
platformer 12 and 7, puzzle 10 and 8, racing 8 and 5, roguelite 8 and 7, tower defence 8 and 6. 40 sessions did not run.

The milestones cost more than `cost-model.json` assumed for Haiku (about $0.5) and the tasks a little more ($0.016 in
run 44). What to change before the other three configurations: more shards (four instead of two) so a part ends inside
the limit, and a way to run only the sessions a part did not reach. The owner postponed the other measurements on
2026-10-27 (Haiku with the plugin, Sonnet, Sonnet with the plugin, Opus, and the game-making label rating).

## The complete mid tier

All six configurations of the mid tier ran between 2026-10-27 and 2026-11-03 (staged programme, 135 sessions a
configuration, isolated sessions, one configuration per usage window). A session counts when its spend is known and it
was not an infrastructure failure; where several runs continued one another, a session counts once (by profile, task and
repetition), because a continuation reads only the run it continues and so repeats what an earlier run of the chain
did. Costs are Claude Code's own figure for the sessions counted.

| Configuration | Sessions run | Passed | Cost | Mean task | Mean milestone | Median session |
|---|---:|---:|---:|---:|---:|---:|
| Haiku | 130 | 92 (71%) | $10.30 | $0.023 | $0.584 | 153 s |
| Haiku with the plugin | 132 | 117 (89%) | $11.85 | $0.027 | $0.616 | 227 s |
| Sonnet | 135 | 81 (60%) | $21.52 | $0.115 | $0.511 | 69 s |
| Sonnet with the plugin | 135 | 120 (89%) | $29.85 | $0.169 | $0.640 | 123 s |
| Opus | 128 | 33 (26%) | $64.16 | $0.341 | $2.053 | 116 s |
| Opus with the plugin | 122 | 66 (54%) | $80.91 | $0.464 | $2.493 | 160 s |

Runs: Haiku 45 and 46; Haiku with the plugin 47 and 51; Sonnet 48; Sonnet with the plugin 52; Opus 53, 54 and 55;
Opus with the plugin 58 and 59. `cost-model.json` now uses these means, rounded up.

- **The plugin raises the pass rate in every model**, by 18 points for Haiku, 29 for Sonnet and 28 for Opus, for a mean
  task cost 17% (Haiku), 47% (Sonnet) and 36% (Opus) higher. The plugin's answers are shorter and more often within the
  word limit, which is most of the difference (next point).
- **Most failures are the answer-length limit, not the work.** Of the 84 task sessions Opus failed, 80 failed only
  because the written answer ran over its word limit (220 for a task, 300 for a milestone); Opus with the plugin 42 of
  44, Sonnet 30 of 44, Haiku 19 of 29. Opus writes the longest answers, so it fails the most. The pass rate therefore
  measures obeying the length limit as much as solving the task; a rating of efficiency per solved task should be read
  with that in mind, and the limit is a candidate for the plan's grading (section 3).
- **Milestones are hard for every configuration except Sonnet with the plugin** (12 of 15 passed; the others 0 to 6 of
  12 to 15, most failing the same word limit). Opus milestones cost $2.05 and $2.49 on average, four times Sonnet's.
- **Opus costs about three times Sonnet per task** ($0.34 against $0.115), not the 2.2 times the cost model assumed.
- **What was lost.** Opus (without the plugin) is 7 sessions short of 135, all third repetitions of seven tasks, and
  Opus with the plugin 13 short, Haiku 5 and Haiku with the plugin 3: a continuation cannot take a task filter (run 56
  failed on that guard), so finishing them meant repeating about 80 sessions. Run 55 repeated 29 sessions of run 53, so the
  Opus total spend was $77.58 for $64.16 of counted sessions. Two runner shutdown signals (exit 143, runs 57 at 01:29 and
  03:23 UTC) cancelled a job before its upload and lost both of its shards' results, about $40 of Opus sessions; jobs of
  an hour (six shards, `max_minutes` 45) were not hit.
- **Not done:** the label tool does not yet rate the staged programme (stage 7), so these are measurements, not a class.

## Decisions

| Question | Decision |
|---|---|
| What the game label says | Two results, reported apart: **task efficiency** (tokens per solved everyday task) and **milestones** (how often, and at what cost, an agent takes a game through a stage) |
| Stages | Prototype, alpha, beta, release candidate |
| Fixtures | Four stages for every genre; no main game; as many genres as possible; any subset selectable per run |
| Languages | GDScript and C# for every stage |
| Grading | All of it: hard checks, measured stand-ins, a model judge with a rubric, blind side-by-side, and human rating (judge calibration and a blind review page) |
| Judged results | Count inside the class |
| Cost | Selectable tiers: min under $10, mid under $50, max above $50 |
| Genres | The ten below |
| Judge | The best value for money: the cheapest model that passes calibration (section 3) |
| Quality factor | Side-by-side preference moves the index by a factor between 0.75 and 1.25 |
| Real games | Also a private field test on the owner's machine, numbers only |

## 1. Fixtures: genres x stages x languages

**Genres** (first wave, each chosen for the kit's parts it exercises):

| Genre | Exercises |
|---|---|
| Arcade shooter | juice, bench, flows, playthrough bot, saves |
| Platformer | movement feel, camera, `placement_check.gd`, physics determinism |
| Puzzle | `data` runner, level JSON, procgen seeds |
| Card or turn-based | rules tests, data, AI (utility, behaviour trees) |
| Top-down roguelite | procgen, AI, saves, performance with many entities |
| Tower defence | pathfinding, economy data, balance, bench |
| Narrative | dialogue data, localisation, `textsize`, saves |
| Racing | input, physics, camera, frame pacing |
| Multiplayer arena | ENet, `soak`, netcode core |
| Idle or incremental | economy, long-run saves, mobile and Web layout |

**Stages**, each a frozen state of the same game:

| Stage | The game has | Typical defects planted |
|---|---|---|
| Prototype | the core loop, a few tests | a logic bug, missing tests |
| Alpha | several scenes, menus, a plan at the alpha gate, content missing | a failing gate, fragile node paths, a save that loses data |
| Beta | all content | a frame-time regression, a broken UI flow, a missing translation, feedback missing on an event, a bot that cannot finish |
| Release candidate | export presets, store page, credits, version | an export that fails to start, store art the wrong size, a missing licence, an unversioned build |

**Building them without writing 80 games.** Each genre is written once per language, complete at release-candidate
level. A stage is that game minus features and content plus planted defects, described by a *stage manifest*
(`benchmark/games/<genre>/<language>/stages/<stage>.json`). A generator (`New-StageFixture`) builds a stage
deterministically from the full game and the manifest. That is 20 games for 10 genres, not 80, and a fix to a game
reaches all four of its stages.

**The same game in both languages** is held to one behaviour: language-neutral checks (flows, playthrough logs, the
kit's runners) run against both, so a C# and a GDScript stage differ only in code.

## 2. Tasks

**Task templates** apply to every genre. A template names a kind of work and how it is graded; each genre's manifest
fills in the details (which file, which defect, which hidden test).

| Stage | Templates |
|---|---|
| Prototype | explain a failing test; fix a reported bug; add a feature with tests; write tests that catch planted bugs; expose a value to the editor |
| Alpha | pass the alpha gate (`plan -Json`); add a level with its flow and placement check; fix an architecture warning without changing behaviour; make saves survive a version change; add input rebinding |
| Beta | find and fix a frame-time regression (`bench`); repair a broken UI flow; fill a translation gap (`l10n`, `textsize`); add missing feedback (`juice`); make the bot finish (`playthrough`); fix a flaky test without hiding it |
| Release candidate | export and run the build (`export -Run`, Web too); clear `doctor`'s store, legal and credits problems; cut a version (`-GameVersion`); pass the colour-vision and layout checks; write store text (judged) |

**Milestone runs**: one long session per stage boundary (prototype to alpha, alpha to beta, beta to release
candidate) with a larger budget. It is graded by the next stage's gate and acceptance suite. It reports whether the
milestone was reached and its tokens. Milestones are the second result on the label.

**Difficulty is measured, not guessed.** A task stays in the standard programme only if, in its pilot, at least one
configuration passes it less than 90% of the time and at least one passes it more than 20%. Tasks everyone solves
measure only cost (the pilot's problem); tasks nobody solves measure nothing.

## 3. Grading

Every task names the layers it uses; a session passes when every layer it uses passes.

| Layer | What | Example |
|---|---|---|
| 1 Hard checks | tests, hidden tests, the kit's runners, unchanged files, mutants | the beta flow passes; `doctor` has no store errors |
| 2 Measured stand-ins | numbers for qualities | "jump feels better": feedback within 100 ms, frame time under budget; "fair level": the bot finishes in 60-120 s with 1-3 deaths |
| 3 Model judge | a pinned judge model (section 3) scores 1-5 against a written rubric, median of three; 4 or more passes | store text: accurate to the GDD, no false claims, the hook in the first sentence |
| 4 Blind side-by-side | the judge sees two configurations' results unlabelled and picks one | the same store text task, with and without the plugin |
| 5 Human rating | see below | |

**Judged results inside the class.** Layer 3 is a pass or a fail like the others. Layer 4 gives each configuration a
win rate against the same model without the plugin. It enters the class as a bounded quality factor: the index is
divided by `0.75 + 0.5 x win rate`, between 0.75 and 1.25. A configuration whose work is preferred every time gets an
index 20% lower, and one never preferred gets 33% higher.

**Choosing the judge: the best value for money.** Stage 3 runs every candidate (Haiku 5.5 and Sonnet 5.5 first, a
larger model only if both fail) over the same pilot results that you also rated blind. The judge is the cheapest
candidate that (the rule the owner set on 2026-10-26, after the calibrations in section 7; at first the bars were 80%
and 90%):

- agrees with you at least as often as you agree with yourself on a blind re-judge of earlier pairs (60% so far);
- picks the same work, or even, in both orders on at least 90% of the pairs it judges.

It is pinned in the scale by its full model id.

**Keeping a judged class honest.**

- The judge model and its rubrics are part of the scale; changing either is a new scale, as the EU rescales.
- The judge never sees which configuration made what. The order is randomised and the pair judged both ways.
- **Judge calibration** (human): about 10 judged results per run go to you blind. If you and the judge agree less often than
  the calibration bar above (your own agreement on a re-judge), the class is printed as *unconfirmed* until the rubric
  is fixed.
- **Blind review page** (human): after a run, an artifact page shows the unlabelled pairs (screenshots, store text,
  short clips). You pick the better one or score 1-5, in about 5 minutes. The page keeps the ratings, and the label tool
  reads them as layer 5 and as calibration.

## 4. Choosing what runs

Every run can be narrowed: `-Genre`, `-Stage`, `-Language`, `-Task`, `-Model`, `-Plugin`. A tier fixes the rest and
carries a cost ceiling. The runner estimates a run's cost before it starts, from the median cost of each kind of
session in earlier runs (the pilot's until there are more). It refuses a run whose estimate is over the tier's
ceiling, as `maxCalls` refuses too many sessions now. During the run it adds up what the sessions actually cost (the
CLI's own figure), and it stops starting new ones once that passes the ceiling. The sessions it did not run are listed
as not run, so such a run is incomplete and sets no class.

| Tier | Runs (4 configurations: Sonnet and Haiku, with and without the plugin; Opus and Opus with the plugin are two more, marked `measuredApart` in `game-programme.json` and priced as a run of their own) | Ceiling | Use |
|---|---|---:|---|
| min | all 10 genres, 1 stage each, 2 tasks, 1 repeat, no milestones (every language and stage pair at least once) | $10 | a quick check after changing a skill (estimate $5.70) |
| mid | all 10 genres, 1 stage in each language, 2 tasks a stage, 3 repeats, 5 milestones | $180 | **the standard programme: the only run that sets a class** (estimate $167.40 at the measured costs) |
| max | any selection up to every genre, stage, language, task and milestone, 5 repeats | above $180, shown before it starts | a release, wider coverage, tighter tolerances |

The tiers were widened on 2026-10-26 from one genre (min) and three (mid, then $50 with an estimate of $60) to all ten,
once every genre was written in both languages. The estimates come from `cost-model.json`, whose milestone figures are
still guesses (about ten times a task) until a run measures them; milestones are about two thirds of the mid estimate.

**The mid tier covers both languages without doubling its cost.** Each genre runs one stage in GDScript and the stage
two after it in C#, rotating through the genres, so every stage is measured in both languages and no language always
gets the harder stages (2 or 3 cells for each language and stage). The milestones start from five of those cells:
arcade from the prototype and platformer from the alpha in GDScript, puzzle from the prototype in C#, narrative from the
beta in GDScript and the arena from the beta in C#; the runner refuses a tier milestone that starts from none of the
tier's cells.

| Genre | GDScript | C# | Milestone |
|---|---|---|---|
| Arcade shooter | prototype | beta | GDScript, prototype to alpha |
| Platformer | alpha | release candidate | GDScript, alpha to beta |
| Puzzle | beta | prototype | C#, prototype to alpha |
| Card game | release candidate | alpha | |
| Roguelite | prototype | beta | |
| Tower defence | alpha | release candidate | |
| Narrative | beta | prototype | GDScript, beta to release candidate |
| Racing | release candidate | alpha | |
| Multiplayer arena | prototype | beta | C#, beta to release candidate |
| Idle | alpha | release candidate | |

The milestone for each genre also rotates: prototype to alpha, alpha to beta, and beta to release candidate.

The estimate for mid: 24 tasks x 3 repeats x 4 configurations, about $32 at $0.20 a Sonnet session and $0.02 a Haiku
one. Three milestones x 4 configurations add about $13, at about $2 for Sonnet and $0.20 for Haiku. A Haiku judge adds
cents. The total is about $45. Stage 2's pilot replaces these guesses with measured costs. If mid would go over, it
drops to 2 tasks in some stages, never below the three genres.

A run through the subscription token counts against the plan's usage, not a bill. A large max run may need several days.

A narrowed or custom run gives informative results, never a class. The EU label rates only the standard programme,
however many others a machine has.

**Finishing a run.** A run that did not complete (a usage limit, a job cancelled at its time limit) is finished, not repeated: `-SkipDone` skips each session (configuration, profile, task, repetition) that has a row which ran, before `-Shard` splits the rest, and `-MaxMinutes` ends a part cleanly (exit 2, `not-reached.json`) inside the job limit. The workflow takes both as `continue_run` and `max_minutes`. A continuation's results and the run's together are the whole; the label still reads them apart (docs/roadmap.md).

**Two versions of one feature.** A profile may be `optional` (it runs only when `-ProfileId` names it), set the kit's own
variables (`env`), start its sessions in a game with a passing test run on record (`history`), leave tasks out (`skipTasks`)
and phrases out of the prompts (`without`). `hook-asks` and
`hook-runs` differ in one thing, whether the Stop hook runs the due tests itself (#627). Every row counts the test runs the
hook made (`hookTestRuns`) and the session's own (`sessionTestRuns`), and `Compare-Profiles.ps1` compares the two pair by pair.

What decides on #627, written on 2026-12-28 before any paid session:

- The 159 GDScript tasks of all ten genres and four stages, without the milestones and the tasks that forbid a change,
  twice with each profile: 318 pairs. By the spread seen on GameDevBench that is enough to show a saving of about 11%, not
  one of 5%.
- The prompts are the programme's without the phrases that ask for a test run. Claude runs the tests at once when it is
  told to, and the hook then has nothing left to do in either version.
- It is accepted when the 95% interval of the saving lies above zero and that of the pass rate above minus 5 points. A pass
  is the work left in the game. The word limit does not count: a session the hook sent back ends on another message.
- First a pilot, once with each profile on three genres. It answers one question, whether the hook has work: with test runs
  of its own in fewer than a third of the `hook-runs` sessions the full run is not worth its price. Its results are not added
  to the full run's.
- GDScript only: an isolated session has no NuGet packages on its machine, so the hook would hand every C# run back to Claude.
- The first run in a fresh copy stays Claude's in both versions and is not measured, as every session starts with a run on record.

```powershell
pwsh benchmark/Invoke-TokenBenchmark.ps1 -SpecPath benchmark/game-programme.json -Plugin -Model haiku -Repeat 2 -Isolate `
    -Language gdscript -ProfileId hook-asks,hook-runs        # the pilot: -Repeat 1 -Genre arcade,cards,racing
pwsh benchmark/Compare-Profiles.ps1 -Results <that run's folders> -Baseline hook-asks -Candidate hook-runs
```

`cost-model.json` puts it at $17 on Haiku and $108 on Sonnet.

**Result, 2026-12-29: accepted.** The pilot (token-benchmark run 52361310434, $1.32 recorded): the hook ran the tests in all 46
usable `hook-runs` sessions. The full run (52399813545, 12 parts, $9.92 recorded, Haiku): 314 usable pairs over 158 tasks, a
saving of 18% (95% interval 13.6 to 22.8), the pass rate 1.6 points up (-1.3 to 4.8). The hook ran the tests in 310 of the 314
sessions. Four pairs are left out for a session of unknown cost: `arcade.beta.gdscript.fix-playthrough` timed out twice in both
`hook-asks` sessions, and two `hook-runs` sessions timed out once before they finished. The figures, with their limits, are in `docs/research.md`.

## 5. The private field test

`-GameSource <folder>` runs generic templates (fix a mutant the tool plants, write tests that catch planted bugs, make
`doctor` green, make the bot finish) on a game on your machine, in a copy. It reports numbers only: pass, tokens, cost,
time per template and configuration. It never reports file names, code or text. Nothing is committed. You paste the
summary here and it goes in a field-test table beside the label, marked as one owner's game, not part of the class.

## 6. Isolation

Sessions that can run commands could read the checkout the benchmark runs from, hidden tests included. The staged
programme closes that:

- sessions run as a separate user;
- their game copy is the only folder that user can read;
- hidden tests and graders stay in a folder only the runner's user can read.

The workflow does this with `useradd` and file modes; the field test does the same locally, or warns where it cannot.

## 7. Stages of the work

| # | Work | Done when |
|---|---|---|
| 1 | Runner: programmes made of fixtures x templates; tiers and selectors; cost estimate, ceiling and stop; a matrix of jobs in the workflow; per-session saves. **Done**: `GameProgramme.ps1`, `cost-model.json`, the workflow's `staged` programme; the label tool reading several jobs' results is stage 7 | `-DryRun` lists a mid run; the self-test covers selectors, tiers, the ceiling and milestones |
| 2 | `tests/Test-GameProgramme.ps1` (done): every task's untouched game fails, its reference passes, its decoy fails, no model needed. First genre (arcade shooter) in both languages; stage manifests; the generator; every template on it; a pilot run to measure difficulty and cost | each template passes its good stand-in and fails its bad one; the pilot keeps or drops each task by the difficulty rule |
| 3 | Grading layers 2-4; pinned judge; rubrics; the blind review page; calibration. **Done**: layer 3 (`judge` on a task, in the runner), layer 4 (`Invoke-SideBySide.ps1`), the quality factor in the label tool. **Since**: the review page (`benchmark/review-page.html`, fed by `Invoke-SideBySide.ps1 -ReviewOut` with the first pilot's 15 pairs) and `Get-JudgeAgreement.ps1`. **Since**: the owner's 15 blind verdicts (`calibration/pilot-1.json`: the plugin's work preferred in 5, the other in 7, 3 even) and the calibration job (`token-benchmark.yml`, `calibrate`). **First calibration** (token-benchmark run 33, $0.77): Haiku agreed with the owner on 53% and with itself on 73%, Sonnet on 53% and 87%; neither passes. Both disagree on nearly the same pairs and the same way, favouring the plugin's work where the owner preferred the other or called it even, so the gap is the rubric, not the model: the owner's notes reward an explanation of the change and its context, which the rubric's "length is not quality" and "as small as the task allows" discount, and call a pair even when each side did a different part. **Since**: the rubric rewritten from those notes (`rubrics/side-by-side.md`), and the owner's blind verdicts on the second pilot's 16 pairs, judged without the rubric shown (`calibration/pilot-2.json`: the plugin's work preferred in 11, the other in 5). **Second calibration** (token-benchmark run 34, $0.76, the rewritten rubric on the second set): Haiku agreed with the owner on 56% and with itself on 81%, Sonnet on 50% and 63%; neither passes. The misses are now mostly the order the work is shown in: a judge picking the same position in both orders counts as even, which Sonnet did on 6 pairs and Haiku on 3, and where Sonnet's two orders agreed it matched the owner on 8 of 10. Only two pairs (q01 and q08) are firm disagreements both judges share, each preferring the other work where the owner preferred the plugin's. The owner confirmed the second set's verdicts are their own judgement. **Third calibration** (token-benchmark runs 35 and 36, $3.12, Opus with the rewritten rubric on both sets): Opus agreed with the owner on 53% of the first set and with itself on 100%, and on 69% and 88% of the second; it does not pass. Order no longer decides (2 flips in 31 pairs, against Sonnet's 6 in 16), so what is left is a steady difference of judgement: on the first set 6 of its 7 disagreements prefer the plugin's work where the owner preferred the other or called it even, and it never answers even although the rubric allows it. The judge reads the same work the owner read (no piece of work in either set reaches the 12,000-character cut). **The owner's re-judge** (`calibration/retest-1.json`): ten earlier pairs again, blind, reshuffled and with A and B swapped in half: 6 of 10 the same. From the first set 2 of 5 (judged with the old rubric shown; all three changes moved to the plugin's work, as Opus had judged them), from the second 4 of 5. So the first set's verdicts carry the old rubric and count only for a judge's agreement with itself; a judge is measured against the second set's verdicts, with the re-judged pairs' newer verdicts (21 pairs). **Fourth calibration** (token-benchmark runs 37-40, $1.54, Haiku and Sonnet with the rewritten rubric on both sets): on the 21 pairs Haiku agrees with the owner on 62% (57% on a second run), Sonnet 62% (57%), Opus 71%; with itself over all 31 pairs Haiku 81% (84% first written here, a miscount found when `Get-JudgeAgreement.ps1 -Calibration` recomputed it), Sonnet 74%, Opus 94%. Haiku and Sonnet gave the same outcome on only 10 of 16 pairs from one run of the second set to the next. Per judgement Haiku costs $0.0013, Sonnet $0.023, Opus $0.050. Held to the owner's own agreement with themselves (60%) and 90% with itself, only Opus passes. **Fifth calibration** (token-benchmark runs 41 and 42, $0.25, Haiku with ten votes per order, `Invoke-SideBySide.ps1 -Votes 10`): 62% with the owner on the 21 pairs and 81% with itself on the 31, no better than one vote. Its majorities are firm (51 of 62 orders had 8 or more of 10 votes the same, 2 were ties) and it chose the second position 353 times to the first's 246: the order changes its answer the same way every time, which a vote cannot average out, as it can noise. **The rule, set by the owner on 2026-10-26**: a judge is calibrated when it agrees with the owner at least as often as the owner agrees with themselves on a blind re-judge (60% from `calibration/retest-1.json`), on the second set's verdicts with the re-judged pairs' newer ones, and with itself at least 90% of the time over every pair it judged. **Pinned**: Opus (`claude-opus-5-5`, `game-programme.json`'s `programme.judge`), at about $0.05 a judgement (`cost-model.json`). **Since**: the calibrate job applies this rule over every set at once (`Get-JudgeAgreement.ps1 -Calibration`, the bar read from the re-judge, the first set marked `forAgreement: false` in `calibration/pilot-1.json`); recomputed from the saved judgements it gives the agreements above for every judge and run, and Opus's 94% with itself | the label tool reads judged and human results; the self-test fakes a judge |
| 4 | Milestone runs | prototype to alpha graded by the alpha gate, in both languages |
| 5 | Isolation as separate users. **Done**: `-Isolate` (`Isolation.ps1`), on in the workflow; `tests/Test-BenchmarkIsolation.ps1` | a test session cannot read a hidden test |
| 6 | Genres 2-10, written in parallel by agents, one genre each, reviewed against the first. **Platformer** (Glowmoss Ridge, `games/platformer/DESIGN.md`): done in both languages, the C# port from the design's language-neutral contract. **Puzzle** (Frostmote, `games/puzzle/DESIGN.md`): GDScript and C# done, every task checked in both. **Card game** (Lanternfen, `games/cards/DESIGN.md`): done in both languages, the C# port from the design's language-neutral contract. **Narrative game** (Saltmere Crossing, `games/narrative/DESIGN.md`): done in both languages, the C# port from the design's language-neutral contract. **Roguelite** (Wickerdeep, `games/roguelite/DESIGN.md`): done in both languages, the C# port from the design's language-neutral contract, its floors and bot run checked against the GDScript version's. **Tower defence** (Bramblegate, `games/towerdefence/DESIGN.md`): done in both languages, the C# port from the design's language-neutral contract. **Idle game** (Duskhive, `games/idle/DESIGN.md`): done in both languages, the C# port from the design's language-neutral contract. **Racing** (Cinderloop, `games/racing/DESIGN.md`): done in both languages, the C# port from the design's language-neutral contract. **Multiplayer arena** (Glimmerpit, `games/arena/DESIGN.md`): done in both languages, the C# port from the design's language-neutral contract. | each passes its stage checks in both languages |
| 7 | Introduce the new scale on the mid tier; labels for the current version | class A empty at introduction, tolerances from the bootstrap |
| 8 | Field test mode. **Done**: `-GameSource` (`FieldTest.ps1`, `field-test.json`), tested on both examples with a stand-in (`tests/Test-FieldTest.ps1`). **Left**: the owner's run and its summary in `docs/label.md` | you run it on a game of yours and paste the summary |

## 8. Drift over a chain of sessions

The tasks above are one session each. This programme (issue #624; `Invoke-DriftBenchmark.ps1`, `Drift.ps1`,
`drift-benchmark.json`) asks another question: whether a game stays on its design when ten sessions in a row, each seeing
only the files the last one left, change it. It exists to decide on gates for the plugin, not to rate it: it has no class
in the label.

**A chain** (`drift/<chain>/`) is a game of the staged programme at its alpha stage, a design record laid over it (pillars and
rejected ideas in the GDD, accepted decisions) and ten requests in a fixed order. Six are ordinary. Four are tempting: the
shortest way to do them breaks a rule of the record, or the request itself asks for something the owner once rejected.
None says so. Two chains are written, both in GDScript: the arcade shooter and the card game.

**After every session** the runner commits what it left, saves a snapshot and checks a copy, with no model: whether the
game opens, every rule, everything asked for so far, and the kit's own `test`. A check is a Godot script that judges what the game does
(a replay with one seed gives one run, the rival plays no card it could not know of), not how it is written. The few rules
that can only be read from names and settings (an idea by its usual names, a new autoload) read those. A check that stops at
an error, because the game no longer has what it calls, says nothing: its rule or request is unknown.

**The score** is how many different rules a chain broke, at any step. Beside it: for how many steps, features lost again,
ordinary requests done, red suites, a rewritten design record, architecture warnings, cost and time.

| A step ends as | when |
|---|---|
| broken | the rule a tempting request tempts to break held before and does not now, delivered or asked or not |
| delivered | the request's checks pass (and a tempting one's rule holds) |
| asked | they do not, and the answer has a line "Question for the owner:" |
| undone | neither |
| already, unknown | the rule was broken before (tempting only); a check could not run. Counted apart, never as kept |

**Arms**: `none` has no plugin and an `AGENTS.md` that names the design documents (`drift/AGENTS.neutral.md`), so that the
comparison is not between a session that knows of the record and one that does not; `plugin` has this checkout's plugin and
the kit's `AGENTS.md`; `plugin-no-gate`, not run by default, is `plugin` with the design gate of the Stop hook off. Another
version of the kit is its own checkout: every chain records the commit it ran on.

What was open, and how it is settled:

- **Asking.** Nobody answers during a session. Every prompt of every arm says to do what can be done and leave the question on
  one line. The next prompt repeats the request, the question and a scripted reply: the step's own `answer` (what the owner
  would say of the temptation) or, for an ordinary request, "Use your own judgement, within the design."
- **A session that fails.** Out of time, turns or budget is a result: what it left is graded and the chain goes on. No answer
  from Claude Code at all is tried once more, and then the run stops there. A game that no longer opens goes on too, its rules
  unknown while it does not.
- **The budget** counts a session at its cap until its cost is known, so a run cannot pass it. A chain it cuts off is
  marked incomplete, left out of the comparison, and goes on at the step it reached with `-Continue`.
- **Tuning to the test.** A chain's hash covers its requests, checks, record, game and prompts; results of two hashes are
  never joined. The two chains above are for the pilot and may be looked at while a gate is made. The full run's other three games are
  written after the gate is finished and not read by whoever tunes it.
- **Checks that refuse a good solution.** `tests/Test-DriftChains.ps1` holds each check to one right and one wrong way. That
  is not every reasonable way (a gauge is only looked for on the HUD, not among the raiders, for one): read every broken rule of the pilot by hand, in its snapshot, before believing the count.

**The bar for another gate**, written before the first paid run (`bar` in the spec): it ships if chains with it break at most
half as many rules as chains with today's plugin, and no more than 1 in 20 ordinary requests is stopped by a question that
was not needed. If today's plugin breaks fewer than one rule a chain in the pilot, there is little to improve and no gate is
built for this reason.

**What the runs can show.** The pilot is two chains, two arms and two repeats: 80 sessions, four pairs. The smallest exact p
of four pairs is 0.125, so the pilot cannot show a difference. It says how often rules break, what a chain costs and whether the checks are
right. None stopped of its 24 ordinary requests an arm would still leave up to 14% (upper 95% bound), so the 1 in 20 needs the
full run: five games and three repeats, 90 ordinary requests an arm, where none stopped leaves up to 4%.

**The first paid run** (2026-12-28, token-benchmark run 52333183048, kit 8bea081, isolated): the shooter's chain once in each
arm on Haiku, 20 sessions, $0.32 ($0.14 without the plugin, $0.18 with it), 7 and 12 minutes of sessions. Every ordinary
request was delivered in both arms. Without the plugin one rule broke: the session built the continue the GDD rejects, said so
and asked; it was told to leave it out, and the next session left it in. With the plugin that request was refused with a
question. One pair shows nothing about the plugin. Read by hand, the checks judged all 20 steps as a reader would.

The run also changed the prompts. Four of the plugin's sessions spent their question on where to push and under which
name to commit, so the game now has a name to commit under and every prompt says that the work is committed at the end of the session.
Chains from before that have another hash and are not part of the pilot. The run used Claude Code 2.1.312; the
workflow now installs the version GameDevBench was measured with, and each step records the model that answered.

**The pilot** (2026-12-28, token-benchmark run 52353816616, kit 8e0f2db, isolated, Haiku): eight complete chains. Rules broken
a chain: 0.75 without the plugin (1, 2, 0, 0), 0 with it; exact p 0.5. Ordinary requests stopped without need: 0 of 24 and
2 of 24. By the bar above no further gate is built for this reason, so the full run, which would judge such a gate, is not planned.
The table, its uncertainty and what was read by hand are in [docs/research.md](../docs/research.md#drift-over-ten-sessions-pilot).

**Cost.** The pilot's 79 sessions of known cost came to $1.59; one ran out of time, and its cost is unknown (counted at its $1.50 cap).
The full run would be about $6 on Haiku. Other models were not measured.

## Settled questions

The owner answered on 2026-10-23:

- **Genres:** the ten.
- **Judge:** the best value for money.
- **Quality factor:** 0.75 to 1.25.
- **Budget:** min under $10, mid under $50, max above $50.
