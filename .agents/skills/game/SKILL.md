---
name: game
description: Use when the user asks where the game stands, what to work on next, or to bring the plan and its GitHub Project up to date.
disable-model-invocation: true
---

# /game: where the game is, and what next

`status` gathers the facts; you judge them, and every judgement cites its evidence. What you conclude goes into files
the user can read (`docs/GDD.md`, `plan/STATUS.md`, `plan/plan.json`); the GitHub Project mirrors the plan, and when the
user has moved an item, the user's move wins.

## 1. Facts

```powershell
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 status -Json      # add -Project <dir> when the game is not the current folder
```

`features[]` (with `taggedTests`, `tasks`, `testedAndPassing`), `plan` (phase, open gates, tasks with `itemId` and
`boardColumn`), `runs` (latest run per command), `git`, `inventory`, `suggestedCommands` (kit commands that are due, each with its reason; a `skill` entry, such as `look`, is a skill to run), `handoffs` (what the `godot-verifier` and
`godot-architect` subagents were last asked and answered, newest first), `warnings`. If `runs.test` is missing or older than
`git.lastCommit`, run `test -Json -Quiet` first so the evidence is current.

## 2. The GDD (first run only)

If `gdd` is null and the game has little or no code yet (a new idea), use `new-game` instead: the user describes the
game and `brief` asks the rest. Otherwise draft `docs/GDD.md` from `${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/GDD.md`. Base it on what exists:
`inventory` (scenes, main scene, autoloads, input actions), the scripts behind them, and any notes in the repository.
Each feature gets an id (F1, F2...), a guessed priority, the kinds of fun it serves (`Fun:`, from `game-design`) and
"Done when" lines describing behaviour you can see in the code. The grammar is fixed: one `Priority:` line, one `Fun:`
line with only kinds or `none` (work that serves no kind of fun, at any priority), the reason after a blank line. After every GDD edit
run `doctor -Json`: a `GDD.md line N` FAIL names its fix; apply that fix as written, never another form, and do not
write `plan/STATUS.md` while one is open. Keep `Status: draft` in it. A game jam entry starts from
`${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/GDD-jam.md` instead (`game-plan`, jam mode).

Then confirm it with the user, section by section, with multiple-choice questions: pitch and pillars, audience, core
loop, the first session, then features in groups of at most four (Keep, Change, Drop, Later), then out of scope; the
other sections only when the user wants them. Write each answer in before the next question. A dropped feature becomes
`Priority: won't` with the user's reason below it; an idea of yours the user turns down goes under Changes (a jam's Cut list)
as `- yyyy-mm-dd, rejected: <the idea>: <the owner's words>` (`game-design`). Remove `Status: draft` only when every section is confirmed. Never measure progress against a draft.

Ask once whether to tag existing tests: a `GDD:F<n>` comment on each test that checks a feature's "Done when", so
`status` can find the proof next time.

### First-session stubs

`gdd.firstSession` lists the GDD's first-session steps (`S1`, `S2`...), each with the `tests` and `stubs` tagged
`GDD:S<n>`. Once the GDD is confirmed, write a stub for each step that has neither:

- `test/flows/first_session_s<n>.stub.json`: a flow in the `ui-flows` format, `"name": "GDD:S<n> <the step>"`,
  `scene` the main scene, and as `steps` what the step says the player does and sees, as far as the node paths exist.
- One `playthrough.stub.json` beside `project.godot`: `"covers"` lists every step's `GDD:S<n>`, `"expect"` one log line
  a step's milestone prints (`"[Run] S3 exit reached"`), the ending last (the `playthrough` runner's format).

No runner plays a `.stub.json`, so stubs never turn a run red. Each stubbed step gets a task
(`plan -Do add -Title "S2 <step> - flow" -Column backlog`). Starting it renames the stub to `.flow.json`, finishes it and
watches it fail before the code (`godot-test-loop`); `playthrough.stub.json` becomes `playthrough.json` once the game's
`--autoplay` bot exists (`automation-hooks`).

## 3. Assess every feature

| Mark | Meaning | Evidence to cite |
|---|---|---|
| missing | no code for it | where you looked |
| started | code exists, some "Done when" lines are not met | files, the unmet lines |
| works | the code meets every "Done when" line, but no tagged test proves it | files, a passing smoke or flow run |
| proven | tagged tests or flows cover every "Done when" line, and `testedAndPassing` is true (else `notPassingBecause` says why) | test names (`file:line`), run time |

### Design and architecture review

Tests passing is not the whole picture. Look for at most five problems, design first, each one line with its evidence;
leave out anything without evidence, and fix nothing here (each finding becomes a task in step 4 or a question in step 6):

- **Design:** each of `design.changes` (a pillar, rejected idea, `won't` feature or accepted decision changed, an autoload no
  decision allows) the user has not answered; each `designCheck` entry that is not `kept` or `no-change` (run the `godot-design-reviewer` subagent with the id alone for `none` and `stale`; a `broken` one is the user's call); a feature serving none of the game's main kinds of fun, except the `must` and `should` support work `status`
  lists as `gdd.supportFeatures` (format problems are `doctor`'s, above); tasks in
  `doing` for `could` features while `must` features are missing; code for something the GDD does not have; a core loop
  (the GDD's) that no tagged test or flow plays through.
- **Architecture:** the `architecture` runner's `warnings` in the latest `test -Json` you ran (run
  `test -Json -Quiet -Runners architecture` if there is none this session), most frequent rule first; `structure`
  when `worse` (what got worse since the saved baseline: report it, and file no clean-up task unless the user asks); an autoload in
  `inventory.autoloads` that no accepted decision's `autoloads` names; a decision whose `Check:` keeps nothing (`warnings`); `docs/ARCHITECTURE.md` missing once the game has an
  autoload or a decision, or its autoloads and main scene differ from `inventory` (the `godot-architect` subagent writes
  and updates it); decisions still `Proposed`; a `todoCount` that keeps
  growing; `handoffs` where the verifier's latest verdict for a check is a FAIL with nothing passing after it, or an
  architect proposal nobody answered.

Write `plan/STATUS.md` (replace it each run): the date and current phase with its open gates; a table Feature | Priority |
Mark | Evidence | Next step; a "Review" section with the findings above (or "nothing found", with what you looked at);
the `warnings` worth acting on; the `decisions` still `Proposed`, which wait for the user; and a "Board changes" section
(step 5).

## 4. Plan tasks

Every feature that is not proven and not `won't` needs a task:
`plan -Do add -Title "<feature> - <next step>" -Feature F3 -Column backlog`; a task that is a gate's evidence adds
`-Gate <gate id>` (the gate waits for it). A task leaves `verify` for `done` when its own acceptance is checked (the
verifier's PASS, or the user's word) and its design check is `kept` or `no-change`, or the user accepted what it found, and a proven feature's tasks go to `done` too (`plan -Do move -Id t3 -Column done`;
several at once as `-Id t3,t4,t5`, one call instead of three). `plan -Do move` refuses
`doing` past the work-in-progress limit; finish or move something back instead. A task for a feature the user dropped goes with `plan -Do remove -Id t3`.

### Production: what must be made

In production (`plan.currentPhase.id` `production`), the next work comes from a written list, not from ideas noted along
the way. `status` warns, one step at a time, while the list is missing. The missing step is the first option in step 6;
when the user picks it, do it as below, then run `plan -Json` and offer the step its warnings name next, if any:

1. **The GDD's Content table is empty** (rows it cannot read are named instead; fix those): draft it from the features, `inventory` and the files (each kind of content,
   how many the first release needs, a `Where` glob such as `levels/*.tscn` or a `Built` number, a priority), then
   confirm it row by row, at most four questions at a time (Keep, Change the count, Later as `could`, Drop).
2. **No dated milestone** (or no `docs/MILESTONES.md`: copy `${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/MILESTONES.md`):
   `plan -Do size`, show the user the must and the whole projection, and trim counts and priorities with them until
   the must fits (when `sizing` has no projection, its `notes` say why: agree the counts with the user and date the
   milestones within production's timebox); then fill `docs/MILESTONES.md` (its format is at its top) with them.
3. **Lines of `docs/MILESTONES.md` it cannot read** (a reused number, a heading without a date, a count that is not a
   number): fix them with the user; a reused number blocks the next step until it is renumbered.
4. **Milestone lines without a task:** `plan -Do milestones` (run again, it adds only what is new). Tasks whose line
   is gone (a renumbered or removed milestone) are named in `warnings`: remove them on the user's word.

A game that keeps its own milestones format (no `<!-- hyperdot milestones -->` first line) is asked for the Content
table only; its milestones stay the user's to keep in step.

List the open tasks tied to no feature, gate or milestone (`plan.unplanned`) in `STATUS.md` under "Unplanned". Two kinds:

- **Work the owner asked for** (`B3 (date): ...` from `requests`) **or another skill filed** (first-session flows
  `S2 ...`, performance budgets, marketing beats) is planned work: link it when a feature or gate fits
  (`plan -Do link -Id t7 -Feature F2`, or `-Gate production.regression` for a bug), and offer it as it stands otherwise.
- **The rest are ideas** noted along the way, not the plan: ask about them four at a time: link to a feature, keep for
  later (`plan -Do link -Id t7 -Phase post-launch`: a task filed in a later phase is not unplanned), or drop
  (`plan -Do remove`, and a rejected line under Changes so no one proposes it again).

A task kept from a finished phase also gets `-Phase production` when it is linked, or `plan` keeps warning that the
finished phase has open tasks.

## 5. The GitHub Project

The project is `projectBoard` in `plan -Json` (`<owner>/<number>`), shown as `plan.board` in `status`. `plan -Do sync` does
this whole step with the GitHub CLI (signed in with the project scope: `gh auth refresh -s project`), so no connector is
needed. If there is no project yet, make one: `plan -Do sync -Board @me` (or the owner's login) creates a private project
titled "<game> plan" with a Column field (Backlog, Design, To Do, Doing, Testing, Done), links it to the game's repository
and puts every task on it; tell the user to set the project's Board view to group by Column (`gh project view <number>
--owner <owner> --web`), which the CLI cannot do. To use a project that exists, `plan -Do link -Board <owner>/<number>`.
`-Column` takes either the column or the option's name, and `-Item` takes a project item id (`PVTI_...`).

Run `plan -Do sync` and read `sync` in the result:
- `moved` tasks were moved by the user on the board: the board wins, and the plan has been updated.
- `itemsMoved` items followed a task you moved in the plan; `created` items are new tasks; `archived` items belonged to
  removed tasks.
- `imported` tasks are items the user added on the board; if one is not in the GDD, raise it under the scope rule below.
- `warnings` name items that are gone or that the kit made for a task nobody links; mention them.

List every item created or moved under "Board changes" in `STATUS.md`. If `sync` fails with `project-credentials`, tell
the user to run `gh auth refresh -s project` and carry on with the plan alone. The plugin's Stop hook runs the same sync
after a turn that changed the plan (`HYPERDOT_PROJECT_SYNC=off` stops it), so the board is rarely behind.

## 6. What next

Run the `suggestedCommands` whose reason is a failed or missing run before judging (a stale `test` makes every mark below unreliable), and list the rest under "Checks due" in `STATUS.md`. End with one multiple-choice question: the three best next tasks, each with its reason in one line (must-haves first,
then what unblocks the current phase's gates, then risks from `warnings` and the review), and "Something else". In
production the first option is the list's missing step (above), or once the list exists the next open task of
`plan.currentMilestone`; at most two options come from the milestone, so one is always a gate other than
`production.content` or a risk. In production a `could` feature waits until the current milestone is done, and an idea
from `plan.unplanned` is offered only once it is linked. A request the user makes in this session comes before all of
it. When the user picks a task, move it to `doing` in the plan (the sync moves the item), and start it with
`godot-test-loop`; the list's step is done as the Production section says, not moved.

When a phase or a milestone ends, show the user what `structure` says got worse, then run `status -SaveStructure` and
commit `plan/structure.json`: it accepts the code as it is as the new baseline.

## Scope rules

- **Not in the GDD, asked for by the user in this session:** that request is the yes. Add a feature (`should` unless they say otherwise,
  with "Fun" and "Done when") or, for a detail of an existing one, a "Done when" line; build it, and say in the reply what you added.
  Ask first only when it goes against a pillar, a rejected idea, a `won't` feature, "Out of scope" or an accepted decision; build the
  part that does not.
- **Not in the GDD, from anyone or anything else** (your own idea, an issue, an item on the board): ask before building: add it
  as a new feature, or drop it. Never build it silently.
- **New structure:** a next task that adds a system, an autoload or a dependency between scenes starts with the
  `godot-architect` subagent, and its decision is accepted before code is written.
- **Too much in progress:** respect the work-in-progress limit; suggest finishing a task instead of starting one.
- **Over the timebox:** when the phase is past its timebox, propose which `could` and `should` features to cut, starting
  with those that serve none of the game's main kinds of fun; a `should` feature with `Fun: none` (support work: crash
  reports, cloud saves) is cut only when the user says so. Never propose cutting tests.
- **Pixel art:** a next task that draws or animates sprites starts by checking `.mcp.json` for an `aseprite` server. If it is
  missing and the user draws in Aseprite, offer `init -McpAseprite "<the folder or Aseprite.exe>"` (`godot-editor-bridge`);
  ask for the path, never guess it.
- **Is it fun:** a new feature names the kind of fun it serves before it is built; if it serves none of the game's main
  kinds, say so when you ask whether to add it, or in the reply when the user asked for it (`game-design`).

## Kit notes

When the kit gets in the way during the session (a command or flag that is wrong or missing, a confusing error, a check
that misses or misfires, a skill that sent you the wrong way, a step that took several tries), append one line to
`docs/kit-notes.md` in the game, in the format at its top: `yyyy-mm-dd <command, skill or subagent>: <what got in the
way> - <what would have helped>`. Create the file from `${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/kit-notes.md` if it is
missing. Do not change the kit from the game's chat; `/retro` and the weekly review turn the notes into proposals.
