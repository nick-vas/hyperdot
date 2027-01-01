# A-to-Z plan for a solo developer

`hyperdot.ps1 plan` tracks a game from first idea to post-launch as seven phases with gates. This page explains
where the pipeline comes from and why the gates are what they are. Commands: `plan -Do init [-Profile jam] | status | done -Id <gate> | reopen -Id <gate>`, tasks with `add | move | remove | link | sync`, production content with `size | milestones`,
all with `-Json` (see [json.md](json.md)).

## Where it comes from

Three inputs, cross-referenced:

1. **The Mehendysis GDD [development plan](https://github.com/Mehendysis/GameDevelopment/blob/main/docs/en/document-your-game/gdd/development-plan.md)**:
   a studio-scale template - pre-production (2 mo), production (12 mo, four milestones), testing (3 mo, alpha then
   closed/open beta), polish and launch prep (2 mo), post-launch - with risks (technical, creative, market) and mitigations.
   Its shape is kept; its team of 15 and 19 months are scaled down to one person.
2. **The Work Loop board (a kanban template)**: Backlog -> Design -> To Do -> Doing -> Testing -> Done
   (the template also uses Code Review, with a list limit as a signal to finish reviews before starting work). Kept as the daily
   loop: `plan.json` `tasks` use `backlog, design, todo, doing, verify, done` and `wipLimit` caps `doing`. "Verify" is where the
   test suite and an agent review replace a human code reviewer.
3. **Public solo-dev guidance** (weak evidence, mostly blogs and vendor posts; used for shape, not numbers):
   - milestone ladder prototype -> vertical slice -> content-complete -> beta -> gold, each retiring one risk;
     when one slips, cut scope, not testing ([Bugnet](https://bugnet.io/blog/milestones-for-indie-game-projects),
     [Wayline](https://www.wayline.io/blog/setting-game-development-milestones-concept-launch));
   - prototype tests whether the core loop is fun; a stranger playing 15 minutes and wanting more is the evidence
     ([Bugnet](https://bugnet.io/blog/project-management-for-solo-game-devs));
   - vertical slice as a PROCEED/PIVOT/KILL gate before production
     ([Claude-Code-Game-Studios skill](https://tessl.io/registry/skills/github/Donchitos/Claude-Code-Game-Studios/vertical-slice));
   - a timebox on the slice, and a scope ladder (MoSCoW) set up front ([Wayline](https://www.wayline.io/blog/launch-first-indie-game-roadmap-solo-devs));
   - Steam "Coming soon" page months before launch, because wishlists compound and each becomes a launch-day notification;
     one Next Fest per game ([Wayline checklist](https://www.wayline.io/game-launch-checklist),
     [Presskit field guide](https://presskit.gg/field-guides/steam-next-fest-guide)).

## The phases

| # | Phase | Weeks* | Question it answers | Automatic gates |
|---|---|---|---|---|
| 1 | Concept | 2 | What is it, and what is it not? | `docs/GDD.md` exists; `docs/RISKS.md` written; `docs/BUDGET.md` (optional) |
| 2 | Prototype | 4 | Is the core loop fun? | CI workflow wired; `docs/TRAILER.md` exists; `docs/DECISIONS.md` has the verdict |
| 3 | Vertical slice | 8 | Can I build and ship one polished piece? | a test runner detected; `export -Run` passes; `docs/TECH-DEBT.md` exists |
| 4 | Production | 24 | Can I build the rest as playable milestones? | `docs/MILESTONES.md` exists |
| 5 | Alpha and beta | 8 | Is it stable, fair, accessible? | no placeholders left; tests green |
| 6 | Release candidate and launch | 4 | Does a clean export run, and can players find it? | `export -Run` passes |
| 7 | Post-launch | 8 | What do players hit, and what next? | `docs/RETRO.md` exists |

\*Defaults for about 10 hours a week; the slice gate re-sizes the rest from measured velocity. Edit `timeboxWeeks`, add or
remove gates freely: `plan.json` is yours after `init`. A manual gate marked done too early opens again with
`plan -Do reopen -Id <gate>`; an automatic gate opens by itself when the project stops meeting it.

Automatic checks: `tests` (the suite is green, see below), `test-framework` (a test framework's runner is detected), `ci` (a GitHub workflow calls the kit's reusable workflow or composite action; a commented-out call does not count), `preset` (an export
preset exists), `export-run` (see below), `runner:<name>` (that runner passed in its last run, see below), `file:<path>` (a folder, or a file that is not empty: an empty
`docs/RISKS.md` is not a risk log; the path is looked up from the repository root, then the Godot project),
`verdict:<path>` (the file, looked up the same way, has a line recording one verdict: `Verdict: PROCEED`, `PIVOT` or
`KILL`, any case, also as a list item, heading or in bold; a list such as `Verdict: PROCEED, PIVOT or KILL` or `Verdict: PROCEED | PIVOT | KILL`, anything
before the word such as `Verdict: (owner to write)`, HTML comments and code blocks do not count; `prototype.verdict` uses
it, and `plan` warns about plans made before, whose `prototype.verdict` still checks `file:`) and
`placeholders` (nothing is left as a placeholder: no `assets.json` entry has `"placeholder": true` and the Placeholders
table of `docs/TECH-DEBT.md` has no row, with or without outer pipes; with neither file, nothing says what is left, so it stays open) and `style`
(`docs/STYLE.md` has a palette and, under Choices, a line `- <yyyy-mm-dd>, style target: …` with a real date that is not in
the future, the line `/look`'s decide mode writes; the template's example and other Choices do not count; `slice.style`
uses it). `beta.artlock` is manual: once it is done, the art checks' warnings become failures
([art-checks.md](art-checks.md)). `beta.audiolock` is manual too: once it is done, `audio`'s warnings become failures
(`audio-style`, [sound-checks.md](sound-checks.md)).

`tests` and `runner:<name>` read this machine's run history too. `tests` holds when the newest full test run (every detected
runner, no `-Filter`) passed and no game file changed since it started, the same evidence the Stop hook and `status` use; a
gate with `"minCoverage": 60` also wants at least 60% line coverage, measured by that run or an earlier full run of the same
files (`test -MinCoverage 60`; C# only, a GDScript game cannot meet it). `runner:<name>` holds when that runner passed in the newest run without `-Filter` that ran it; later edits do not
reopen it, but a run that failed before its runners, such as a build error, does until the runner passes again. While one is open, `nextActions[].detail` says why ("The suite is red since the full test run of …") and what to
run. A run in CI does not count, and a fresh clone starts with them open. Once a later phase has begun they stay met, with a
warning when the suite is red or the game changed: a passing `test` or `export -Run` that closes a phase's last gate writes the
next phase's `startedAt` to `plan.json` (commit it), so the next edit does not send the plan back. In an older plan, whose
later phases have no `startedAt`, `plan` writes today's date there once a recorded run covers the game; until then it waits in the phase
with the open gate, and gives that phase no date. A failing test in `quarantine.json` does not hold `tests` open: `plan` and `status` warn of it. Plans made before `test-framework` have `tests` on `slice.tests` and
`jam.tests`, which only ask for a framework: `plan` still reads them that way and warns until their `check` is changed.

`export-run` reads this machine's run history (`.godot/hyperdot-history.jsonl`): it holds when every preset this machine
can launch (its own desktop platform, and Web in a browser) passed its newest `export -Run` and was launched. A run that
skipped the launch, a run of other presets, a failed run and runs without `-Run` do not count; `nextActions` names what
failed or was never launched, and the command to run. It is per machine: an export in CI does not count, and a fresh
clone or a second worktree starts with it open. When no preset can be launched here (an Android-only game), it is marked
by hand with `plan -Do done` after `export -Run` passed where one can. Once a later phase has begun, a newer failure no
longer reopens it: it becomes a warning, so one failed experiment does not send the plan back. For `jam.export` it
checks the launch, not the upload to the jam site. Plans made before this check had `preset` on `slice.export`,
`jam.export` and `launch.gold`; `plan` warns about those until their `check` is `export-run`. A gate with
`"optional": true` (`concept.budget`) is listed while open but does not hold its phase back.

## Rules baked into the gates

- **Scope is the only variable.** A phase past its timebox produces a warning that says cut scope or kill; testing and the gate stay.
- **Kill criteria are written before the prototype**, so the verdict is not made while attached to the work.
- **Every milestone is a playable build** that someone other than you can run.
- **Quality is automated where it can be**: tests, `validate`, `smoke` and `export -Run` are the gates agents can verify themselves;
  playtests and verdicts are manual gates that need a human.
- **The trailer is written before the game.** `prototype.trailer` wants `docs/TRAILER.md` (template
  `ci/godot/templates/TRAILER.md`): genre in the first 5 seconds, then the hook, content last; three standout moments; every
  core mechanic with the on-screen feedback a viewer would see. A prototype nobody can picture a trailer for is weak, and a
  mechanic with no visible feedback is design work now. Derek Lieu's talk: [docs/gdc/make-the-trailer-before-the-game.md](gdc/make-the-trailer-before-the-game.md).
- **Marketing starts in the vertical slice**, not after the beta.
- **A slice measures, not only impresses.** It lists its tech debt (`slice.debt`: every hacked, stubbed or unstarted system
  and what it costs at the size of the whole game, template `ci/godot/templates/TECH-DEBT.md`) and meets a frame budget on its
  busiest scene filled as the finished game will be (`slice.budget`, manual, with `bench -Scene ... -BudgetMs ...`). The verdict
  says PROCEED only for the intended experience, not a feature list or a tech demo. Volition's record across five games:
  [docs/gdc/vertical-slice-challenge.md](gdc/vertical-slice-challenge.md).

## Tasks and the GitHub Project

Day-to-day work lives in `plan.json` `tasks`, edited with commands so an agent cannot corrupt the file:

```powershell
pwsh ci/godot/hyperdot.ps1 plan -Do add -Title "Paddle feel pass" -Column todo
pwsh ci/godot/hyperdot.ps1 plan -Do move -Id t1 -Column doing      # refused past wipLimit
pwsh ci/godot/hyperdot.ps1 plan -Do move -Id t1 -Column "To Do"    # a column name works too
pwsh ci/godot/hyperdot.ps1 plan -Do move -Id t1,t2,t3 -Column done  # several in one call: all move or none (each call reads the project)
pwsh ci/godot/hyperdot.ps1 plan -Do remove -Id t1                  # delete a task
```

Columns map onto the Work Loop: `backlog` Backlog, `design` Design, `todo` To Do, `doing` Doing, `verify` Testing, `done` Done.
`-Column` (in `add`, `move` and `link`) takes a column id or the name of the project column it maps to, case-insensitive and by
prefix as sync matches options, so `"to do"` and `"Done 🎉"` work; `plan.json` always stores the id. `remove` deletes a task;
a removed task's id is never given again (`lastTaskNumber`), and its item is archived by the next sync (`project.toArchive`).

### Production content (#370)

How much the first release builds is the GDD's **Content table**: each kind of content (levels, enemies, items...), how
many the first release needs, `Where` (a glob of the files one unit is, `levels/*.tscn`, so the kit counts what exists),
`Priority` (must when empty, should or could) and `Built` (a number for what the kit cannot count). `status` reports built
against planned.

```powershell
pwsh ci/godot/hyperdot.ps1 plan -Do size          # at slice.verdict, and again after each milestone
pwsh ci/godot/hyperdot.ps1 plan -Do milestones    # a task per line of docs/MILESTONES.md, linked to production.content
```

- **`plan -Do size`** measures the rate since the vertical slice began: every unit built so far (counted, or the Built
  column), all kinds pooled, over the calendar days since the slice's clock started, so content that existed before
  the slice makes the rate look faster than it is. A `Where` glob counts the project's files outside `addons/`, hidden
  folders and folders with a `.gdignore`, and not Godot's `.import` and `.uid` files. It projects the must content left, and all of it, as a range (the rate times
  0.67 to 1.5), against what is left of production's timebox: `fits` yes, maybe or no. Fewer than three units built is
  marked `lowConfidence`, since a slice builds one or two and the first may carry the systems' cost. Calendar days answer
  "does it fit the timebox", not effort; measure again after each milestone, where the cost is production's own.
  `slice.verdict` asks for the scope ladder to be re-sized with it.
- **`docs/MILESTONES.md`**, written by `plan -Do init` from the template: `## M<n> <name> - yyyy-mm-dd` sections with
  `- <kind>: <count>` lines (a note may follow the count: `- levels: 4 (forest)`; `###` headings inside a milestone
  are fine) and a `Test:` line (what a person or a bot plays end to end, such as a playthrough
  checkpoint). The same kind twice in one milestone adds up (`- levels: 1 (forest)` and `- levels: 2 (caves)` are three
  levels, one task). Each milestone has its own number: a second `## M2` is reported (in the gate's detail and, in
  production, as a warning) and its lines are skipped, and `plan -Do milestones` refuses until it is renumbered, since
  tasks are keyed on milestone and kind and the two would overwrite each other's (#390). An open milestone task whose
  line the file no longer has (a renumbered or removed milestone) is a warning that names it. `production.milestones` (check `milestones`) holds until the milestones are 2 to 6 weeks apart, each has
  a Test line, and together they build every must count of the Content table. A file without the template's first line
  (`<!-- hyperdot milestones -->`), a game's own format, is checked for existence only, as before.
- **`plan -Do milestones`** adds a task per milestone line (`M2: levels x3`), with its `milestone`, linked to
  `production.content`, keyed on milestone and kind; run again, it adds only new lines, updates the title of a line
  whose count changed, and does not bring back a task removed with `plan -Do remove`. A `## M<n>` heading without a
  readable date is reported, not skipped. Milestones are due by the local date. A milestone past its date with open tasks is a warning: cut
  its could, then should scope, never testing.
- **`production.content`** (`"contentCounts": true` in the template) stays manual, but must content short of its count
  holds it open, with the counts in its detail. Counts never pass it; the milestone tasks are the evidence.
- Tasks record `addedAt`, and `doneAt` while in `done`, so later reports can measure from tasks too.
- **While the phase is production**, `plan` and `status` warn while the list of what the release needs is missing, one
  step at a time: no GDD, then Content rows the kit cannot read (their problems), then a Content table with no row,
  then no docs/MILESTONES.md, then one in the template's format with no dated milestone, then its lines the kit cannot
  read (a heading without a date, a reused number, a count that is not a number; only a reused number holds back the
  next step, since only it stops `plan -Do milestones`), then milestone lines with no task
  (naming them; a line whose task was removed with `plan -Do remove` does not count). A game that keeps its own
  milestones format is asked for the Content table only, which `production.content` reads either way. Without that
  list the next work is whatever ideas were noted before. `currentMilestone` is the earliest milestone with open tasks,
  where production's next work comes from, and `unplanned` lists the open tasks tied to no feature, gate or milestone,
  leaving out those filed in a later phase: work to link (the owner's requests, tasks other skills filed) or ideas to
  link, keep for a later phase (`plan -Do link -Phase`) or drop, which `/game` lists and offers only once linked.
- Jam plans have no Content table and none of this.

### Tasks, gates and phases (#367)

A task's `phase` is the phase it belongs to. Without more it is the phase that is current when the task is added (or, for
an item added on the board, synced). Two options say more:

```powershell
pwsh ci/godot/hyperdot.ps1 plan -Do add -Title "Whole run on a gamepad" -Gate slice.feel   # evidence for a gate
pwsh ci/godot/hyperdot.ps1 plan -Do link -Id t38 -Gate slice.style                         # an existing task
pwsh ci/godot/hyperdot.ps1 plan -Do add -Title "Steam page copy" -Phase launch              # later work, filed on purpose
pwsh ci/godot/hyperdot.ps1 plan -Do link -Id t12 -Phase post-launch                         # an existing task, kept for later
pwsh ci/godot/hyperdot.ps1 plan -Do done -Id slice.feel -Override                           # done although its tasks are open
```

- `-Gate <gate id>` ties a task to a gate. The task's phase becomes the gate's phase, so `-Phase` must agree with it.
  `plan -Do link -Id t1 -Gate none` unlinks it (it keeps its phase).
- `-Phase <phase id>` files a task in another phase: later work kept on purpose, or an old task brought into the
  current phase (which clears the "phase is complete but tasks are still open" warning). The phase is stored as the
  plan spells its id. `link -Phase` refuses a task that is a gate's evidence in another phase (unlink it in the same
  call with `-Gate none`) and a milestone's task (it follows docs/MILESTONES.md).
- **A gate waits for its tasks.** It is met only when every task linked to it is in `done`, whatever its check is: an
  automatic gate that its file or test meets stays open while a linked task is open. `plan -Do done` refuses a manual
  gate with open tasks (`gate-tasks-open`). `-Override` marks it done anyway, and the gate keeps `overriddenTasks` (the
  ones that were open) until `plan -Do reopen`; a task linked after the override holds the gate again.
- **A finished phase stays finished.** Once a later phase has begun, an open task of one of its gates (linked late, or
  moved back out of `done`) is a warning, not a reason to go back a phase. Moving the last task a gate waited for to
  `done` starts the next phase's clock, as `plan -Do done` does. `plan`'s next actions list each gate's `tasks` and `openTasks`, and the
  console prints "waiting for t1, t2" under the gate.
- **Warnings.** Open tasks of a completed phase (it closed without them: finish them, link them to a gate of the current
  phase, or remove them), a task linked to a gate `plan.json` no longer has, and more tasks in `verify` than `verifyLimit` (in `plan.json`; three times `wipLimit` without it). A gate with no
  tasks is not a warning: most gates need none.
- **`verify` means "tests green, waiting for acceptance".** A task goes there when its change is made and the tests pass
  (`verify-before-done`). It goes to `done` when its own acceptance is checked: the verifier's PASS for what it can check,
  or the owner's word for a call by eye or hand, once [the design check](#the-design-check) was made. A task the owner drags to Testing on the board counts the same. It does
  not wait in `verify` until its whole GDD feature is proven.

**GitHub Project sync** (`plan -Do sync`) is **experimental**: it has met only a stand-in `gh` so far (the live run waits, and
the open items are under GitHub Projects in [roadmap.md](roadmap.md#github-projects)). It keeps the plan the source of truth
and uses a GitHub Project as the place you drag things. It needs the GitHub CLI signed in with the `project` scope
(`gh auth login`, then `gh auth refresh -s project`; or `GH_TOKEN` holding a token with that scope). The kit never reads or
stores the token.

**Setup is one command.** `plan -Do sync -Board @me` (or `-Board <login>` for another user or an organisation) makes a private
project titled "<game> plan", adds a single-select field **Column** with the six columns above, links the project to the game's
GitHub repository when its git `origin` is on github.com, puts one item per task in its column, and saves `project.owner` and
`project.number` in `plan.json`. GitHub's built-in Status field offers only Todo, In Progress and Done and the CLI cannot change
its options, so the kit adds its own field; set the project's Board view to group by **Column** once (`gh project view <number>
--owner <owner> --web`; the CLI cannot create or edit views). To use a project that already exists, `plan -Do link -Board
<owner>/<number>` (a project URL works too) or `plan -Do sync -Board <owner>/<number>`.

After that `plan -Do sync` with no arguments:
- creates a draft item for a task with none, in the matching column;
- moves a task when its item was moved to another column (the board wins on column only);
- moves an item when its task was moved in the plan (`plan -Do move`). Each task records the column its item was in at the last
  sync (`boardColumn`), so an item in another column was moved on the board, and an item still in that column follows the task;
- reports an item that is gone (archived or deleted) and leaves it alone;
- turns an item you added on the board, in a column the plan maps, into a task in that column (in the current phase). An item
  whose body starts `plan task <id>` was made by the kit for a task that no task links now: it is reported, not imported;
- archives the item of a task removed with `plan -Do remove`; nothing is ever deleted.

Item ids are the project's node ids (`PVTI_...`; `gh project item-list <number> --owner <owner> --format json` shows them):
`plan -Do link -Id <task> -Item <id> -Column <column>` ties a task to an item made by hand. Options are matched by name prefix, so
`Done 🎉` matches `done`; override per column under `project.columns` in `plan.json` (sync and `link -Board` keep it). A task in a
column the plan does not have stops the sync before any call.

The plugin's second Stop hook (`hooks/project-sync.ps1`) runs the same sync after a turn that changed the plan's tasks and
the plan has a project, so the board follows without anyone asking. It keeps a hash of what it last synced in
`.godot/hyperdot-project-sync` (an unchanged plan costs no call), never blocks the turn, and turns a failure into a one-line
notice. `HYPERDOT_PROJECT_SYNC=off` disables it.

`tests/Test-ProjectSync.ps1` runs these steps (and the hook) against a stand-in `gh` on every change, and with `-Live` against
GitHub with a private project it creates and deletes (the Project sync workflow, with a `HYPERDOT_PROJECT_TOKEN` repository
secret: a personal access token with the `project` scope, since the workflow's own token cannot reach a user's projects).

## Release dates

Steam's dates depend on each other, and a missed one moves the release. `plan.json` has an optional `release` block
(dates as `yyyy-MM-dd`, `null` until known), and `plan` and `status` warn when a rule from
[store-and-legal.md](store-and-legal.md) cannot be kept; they never fail:

| Field | Meaning | Warns when |
|---|---|---|
| `date` | The planned release day; nothing is checked without it | - |
| `steamFeePaid` | When the Steam Direct fee was paid | fewer than 21 days before `date`, or unset with fewer than 21 days left |
| `comingSoon` | When the Coming Soon page went (or goes) live | fewer than 14 days before `date`, or unset with fewer than 14 days left |
| `storePageSubmitted` | When the store page went to review | fewer than 15 business days before a `comingSoon` that is still ahead, or unset with fewer left |
| `buildSubmitted` | When the build went to review | fewer than 15 business days before a `date` that is still ahead, or unset with fewer left; before `storePageSubmitted` (the page is reviewed first) |
| `nextFest` | The first day of the Steam Next Fest the game takes part in | on or after `date` (do the last Next Fest before launch), or an edition Valve cancelled (February 2027) |
| `demoSubmitted` | When the Next Fest demo went to review | after 3 weeks before `nextFest` (5 with `pressPreview`), or unset once that day has passed |
| `pressPreview` | `true` when the demo is in the press preview | - |
| `launchDiscount` | `{ "percent": 10, "days": 7 }`, the optional launch discount, or `null` | outside 10 to 40%, or 7 to 14 days |
| `discounts` | The planned discounts: `{ "name", "start", "end", "percent", "seasonal" }` each, `seasonal` for a seasonal sale's own discount. A discount lasts `end` minus `start` days, as Valve counts them (its 7-day launch discount runs November 15 to 22): a 1-day discount ends the day after it starts | below; a bad entry (dates that do not parse, an `end` on or before `start`) is skipped with a warning and left out of `calendar.ics` |
| `comparables` | LootRadar slugs of comparable games (`lootradar.gg/game/<slug>`), for `calendar` | - |

Valve aims at 3 to 5 business days a review, but since November 2026 it says up to 12, so the kit asks for 15 (`$SteamReviewLeadDays` in
`ci/godot/lib/Plan.ps1`, checked 2026-12-30); business days are Monday to Friday (public holidays are not
known to it). From two weeks before `date` the release date is locked on Steam, which `plan` notes. `plan -Json` returns
the timeline as `release` ([json.md](json.md)): days and business days left and each deadline.

The discounts are checked against Steam's discounting rules (Steamworks "Discounting", read 2026-11-16): none in the 30 days
after release but the launch discount; any other discount 10 to 95% and 1 to 14 days; 30 days from the end of one
discount (the launch discount included) to the start of the next; no two at once. A seasonal sale's own discount is exempt
from the 30 days between discounts, both ways, and runs as long as the sale, but not from the 30 days after release: a
game still in them joins the sale part-way, once they end. `deadlines.firstDiscount` is that day.

## Marketing calendar

`calendar` (and the `/calendar` skill) puts the release against the events it is planned around: Steam's seasonal sales,
Next Fest editions and themed fests (from Valve's [Upcoming Steam Events](https://partner.steamgames.com/doc/marketing/upcoming_events)
at run time), the most-joined itch.io jams, Epic's giveaways and discount windows, and the prices of comparable games from
[LootRadar](https://lootradar.gg)'s public API. It says which seasonal sales the game can join, whether `nextFest` is an
edition Valve lists (or which is the last one before release), warns about a discount marked `seasonal` that falls in no
seasonal sale Valve lists (only those four are exempt from the 30 days between discounts), and writes `calendar-results/calendar.ics` for a calendar
app. `plan` itself stays offline: only `calendar` reads the network, and it caches each page for 6 hours.

## The GDD, `status` and `/game`

`docs/GDD.md` (template: `ci/godot/templates/GDD.md`) is the game's scope. Features are headings of the form
`### F3 Lives and game over`, each with a `Priority:` line (must, should, could, won't) and `Done when:` bullets. Tests that
prove a feature carry a `GDD:F3` tag in their name or a comment; `examples/csharp` shows the convention. The other
sections (audience and expected rating, the loop at three scales, the first session step by step, world rules, what
failing costs, content counts and length, open questions, changes) are for people and agents; `status` reads the
pitch, the pillars, the features, what is out of scope and the rejected ideas, and the Stop hook guards some of them ([below](#the-design-record)).

`status -Json` reads all of that, plus the plan, the latest runs, git activity and an inventory of the project, without
judging anything ([json.md](json.md)). The `game` skill (`/game`) does the judging; start every session with it:
1. the first time, it drafts the GDD from the code and confirms it with you section by section;
2. it marks each feature missing, started, works or proven, with evidence, in `plan/STATUS.md`, with a short design and
   architecture review: at most five problems with their evidence (features that serve no kind of fun, scope drift,
   `architecture` warnings, autoloads no decision covers, subagent verdicts nobody acted on);
3. it adds a plan task (`plan -Do add -Feature F3`) for each feature that is not proven;
4. through `plan -Do sync` (experimental), it creates and moves project items. An item you moved since the last run keeps your column: each task
   records the column its item was in (`boardColumn`), so an item that is somewhere else was moved by you;
5. it ends with the three best next tasks to pick from. In production, the first is the missing step of the list of what
   must be made (the Content table, the milestones, their tasks), or once it exists the current milestone's next task;
   tasks in `unplanned` are linked, kept for a later phase or dropped, and offered only once linked.

Scope rule: what you ask for directly and the GDD does not contain, the agent writes into the GDD and builds, without asking again; it still
asks when the request goes against a pillar, a rejected idea, a `won't` feature, what is out of scope or an accepted decision. An idea of its own, or one
from an issue or the board, it puts to you first: add it as a feature or drop it.

The `weekly-review` skill writes `plan/reviews/<date>.md` (done, health, phase, risks) and proposes next week's tasks.
It also reads `docs/kit-notes.md`, the line the agent appends each time the kit got in the way (`init -Agents` creates the file), and proposes up to three kit changes for you to approve; approved ones become kit pull
requests through `/retro`, never on their own.
Run it every Friday as a **local scheduled task in the Claude desktop app**, which can reach the game folder, the kit and the
GitHub CLI at once (a cloud task gets only a fresh clone of a GitHub repository):
1. Code tab → **Scheduled** → **New task** → **Set up manually**.
2. Name `weekly-review`; instructions: `Run the weekly review of this game (the weekly-review skill).`
3. **Advanced settings** → turn on **Only on this computer**; **Local folder**: the game folder.
4. **Trigger**: Weekly, Friday, the time you want (local time, so Athens time on an Athens PC).
5. Create it, then **Run now** once and choose "always allow" for the kit's commands, so later runs do not stall on prompts.

It runs only while the app is open and the computer awake; a missed Friday runs once when the PC wakes. The skill is not
manual-only on purpose: a scheduled prompt can start only skills Claude is allowed to invoke.

## The design record

A game drifts from its design one reasonable change at a time, and tests do not notice: a shop in a game whose pillar says
nothing is bought passes them all. So the plugin's Stop hook compares the game's design record with the one it last saw, by
rule and without a model, and shows each change once, with its file and line. The agent then has to put it to you, say where
you asked for it, or undo it. `status` lists the changes not shown yet (`design` in [json.md](json.md)). What counts:

| Rule | Reported when |
|---|---|
| `gdd-removed`, `gdd-draft` | the confirmed GDD is deleted, or says `Status: draft` again |
| `pillar-changed` | a list item under "Pillars" is reworded or removed |
| `rejected-changed` | a `rejected` line under "Changes" or "Cut list" is reworded or removed |
| `wont-changed` | a `won't` feature is removed, renamed or given another priority |
| `must-untested` | the last test tagged with a `must` feature's `GDD:F<n>` is gone |
| `decision-changed`, `decision-removed` | an accepted decision's text, status or a `Check:` line changes, or its file is gone |
| `decision-accepted` | a decision is newly `Accepted`, which only the owner decides |
| `autoload-undecided` | a new autoload, or one that loads something else, that no accepted decision names on its `Autoloads:` line, or one whose decision is no longer accepted |

Not reported: anything while the GDD is a draft (decisions and autoloads still are once there is a decision), additions, changes of
case, spacing, wrapping or emphasis, a moved file, an autoload saved by its uid, changes that arrived by a pull, a merge or a
branch switch, and taking back a change right after it was shown (from the stop after that on, undoing it is a change like any other,
and so is accepting a decision again that was shown as newly accepted). A game with neither a GDD nor decisions is left alone.

A decision ([ADR.md](../ci/godot/templates/ADR.md)) says what it allows and what keeps it:

```
Autoloads: Music, Settings
Check: GDD:F3
Check: architecture too-many-autoloads
```

`Check:` is `GDD:F<n>` (a tagged test), a `.flow.json` file, `architecture <rule>` (a rule set to error in
`architecture.json`) or `review` (only a person can tell). `status` warns about one that names nothing and about accepted
decisions without any.

The first time, without a record, the hook compares with the commit where the branch left its copy on the
server, if nothing was pushed to it from here, else the default branch. After that it uses its
own record in `.godot/hyperdot-design.json`, never a passing test run: that run already holds the change.

What it cannot do:

- tell who approved a change, or see a feature that strays from the design without touching the record (a shop built as a plain class): that is for [the design check](#the-design-check);
- see a change committed to the default branch, here or on the server, before the hook first ran, or one that a fresh clone finds on
  its own branch on the server, such as what an earlier cloud session pushed;
- see a change the agent itself pushed, merged on the server and pulled back within one turn: it looks like the owner's;
- see a change committed on another branch or worktree of this machine, if a stop came between that commit and its merge;
- without git, see changes before the game has a `.godot` folder, where the record is kept. Deleting that folder loses the record, so
  a change on a branch may be shown again.

A typo fixed in a pillar is shown once like any other rewording. `HYPERDOT_DESIGN_GATE=off` turns it off.

## The design check

The design record is guarded by rule. What no rule can find, a rejected idea under a new name or a feature that works against a pillar, is
judged by the `godot-design-reviewer` subagent, which did not write the change. In 40 trial runs on small, plain changes (Sonnet, 2026-12-28) it found all 20 planted breaks and raised 1 false alarm in 20 ordinary changes; on real tasks it is not measured.
The trial is in [benchmark/design-check](../benchmark/design-check/README.md). Read its answer as a second opinion.

- **When:** a task moved to `verify` (or past it to `done`), and a milestone whose tasks are all built. `plan -Do move` and `status` say that a check is due. It never blocks.
- **It gets the id and nothing else** ("have godot-design-reviewer check t3"), so the conversation that wrote the change cannot argue for it.
- **`plan -Do check -Id t3`** gives it the rest: the pillars, rejected ideas, `won't` features, "Out of scope" entries and accepted decisions as they were
  before the work began, those added since (marked), what the work did to the record, and every changed file of the game,
  assets and add-ons too (not `docs/` outside the design record, Markdown beside `project.godot`, the kit, or folders with a
  `.gdignore` but for their C# code; over 200 files, the deepest are given as folders).
- **The answer** is `KEPT`, `BROKEN` with the rule and `file:line`, or `NOT RUN`. It is kept on the task in `plan.json`, so commit the plan. A broken rule goes to you: change
  the work, or change the design. Moving the task to `done` accepts it.
- **`status` says** when a task in `verify` has no check, was changed after it, or broke a rule, in a fresh clone too (a shallow clone without the commit where the task began says so: `git fetch --unshallow`). A task that changed no game file needs none. A game with no GDD, a draft, or one that names no such rule
  is told that there is nothing to check against, not that it passed.

Where a task began is the commit at `plan -Do move -Column doing` (or a move on the board). One that goes straight to `verify` counts from where its branch left the
default branch, else from the last commit before the task was added. Work committed before that is not seen, and `status` says that it cannot know. So move a task to `doing` before the first edit.

What it cannot do:

- tell tasks apart that were built at the same time: it judges all that changed since the start and says when a finding is another task's;
- notice later edits to a milestone's files (a new or reopened task in it is noticed);
- notice after a check that a new file was added, if none of the files it judged changed (it may be another task's);
- see pictures or play the game, or stop anyone from recording an answer by hand;
- be kept from editing by anything but its instructions: it has a shell for git.

## Code structure over time

`architecture` warns about the code as it is now, so a game can get a little worse with every task while each run stays green.
`status -SaveStructure` saves a point to compare with, `plan/structure.json` beside `project.godot`; commit it. From then on `status` scans the code
again and names what got worse, with the files (`structure` in [json.md](json.md)). It never fails, and it proposes no clean-up:
in [a study of clean-up within a task](https://arxiv.org/pdf/2612.01914) it did not solve more tasks.

Save it when a phase or a milestone ends, once you have read what got worse: the new point accepts the code as it is, and the
command shows once more what it accepts. Nothing saves it for you, and without the file `status` says nothing.

| Reported | When |
|---|---|
| an `architecture` rule | it has more findings, and more per 1,000 code lines (`audio-on-master`: per scene; `too-many-autoloads`: more autoloads over the limit, whatever the code's size) |
| oversized functions | there are more, they are a larger share of all functions, and they are more lines over the limit (so splitting a giant function is no decay) |
| a function that was oversized | it grew by half the limit or more, or another in the same file took its place and is that much longer, whatever the code's size |

A function is oversized above 50 code lines (`maxFunctionLines` in `architecture.json`, 0 for no limit), in GDScript and C#
alike. A code line holds a letter, digit or underscore: blank lines, comments, text in strings and braces alone do not count, so C#
is not longer for its style. 50 is also [ESLint's default](https://eslint.org/docs/rules/max-lines-per-function), which counts blank lines and comments too.

A rule is left out, and `status` says so, when it was switched on or off, reads other settings, or finds something else after an update
of the kit or a move across Godot 4.8. A new severity alone changes nothing. Moved and renamed files are matched by name or count, functions by name and size, so
beside real decay a file or function that was renamed and changed at once may be named for more than it added. The first branch of a C# `#if` is read.
The scan makes `status` slower once there is a baseline: 9 s instead of 2 s with 600 scripts, in one try.

**Not measured:** whether games made with the kit get worse at all (#624), and every threshold here: any rise counts, 50 lines, half
the limit. They are choices. Limits: complexity and duplicated code are not looked at, property accessors are not
counted as functions, one oversized function replaced by a longer one in another file is not seen, and more findings in a game that grew faster are in the numbers but not called worse.

## Jam mode, risks, money and exit criteria

`game-plan` also covers what the gates only point to:
- **Jam mode:** a jam of 2 to 9 days starts with `plan -Do init -Profile jam` (`ci/godot/templates/plan-jam.json`):
  five phases sized in days (`timeboxDays`) for a 7-day jam, from the day table of `ci/godot/templates/GDD-jam.md`:
  theme and core feel (1), loop (1), must-haves (3), export and submit (2), then 3 days after the jam for the
  retrospective. Scale `timeboxDays` to the jam; an overrun warns in days. Its gates (`jam.*`) follow the day table:
  `jam.platform` first, `jam.gdd`, `jam.feel`, `jam.loop`, `jam.tests`, `jam.musthaves`, `jam.credits`, `jam.export`,
  `jam.fixes`, `jam.submit`, `jam.retro`. The first question is "browser build?": Godot 4.7 and 4.8 refuse to export C# to the Web
  ([mobile-web.md](mobile-web.md), measured: "Exporting to Web is currently not supported in Godot 4 when using
  C#/.NET"), so a browser jam is made in GDScript.
- **A risk log** at the concept stage (`docs/RISKS.md`, gate `concept.risks`): the top five risks with likelihood,
  impact, and how and when each is retired; a system the developer has never built is one.
- **Budget and runway** (`docs/BUDGET.md`, the optional gate `concept.budget`) as categories the user fills in (people,
  outsourcing, workspace, software, licences, events, marketing, ratings, taxes; cash, payouts, funding), the business
  model, and the fairness rule (never sell an advantage over other players).
- **Sharper alpha and beta exit:** a placeholders table in `docs/TECH-DEBT.md` and `"placeholder": true` entries in
  `assets.json`, both empty for `beta.placeholders`; bug classes A and B, a statement of completion at alpha, and a
  release plan at beta. The marketing cadence and the release ladder are in `store-page`.

## Not covered (yet)

Team roles and live-ops staffing from the studio template (a solo plan has one role). Platform certification for
consoles. Regional ratings. Add them as gates in `plan.json` if they apply.
