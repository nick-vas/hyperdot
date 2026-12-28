# GameDevBench with and without the plugin

[GameDevBench](https://github.com/waynchi/gamedevbench) (Apache-2.0) has 333 Godot tasks made from tutorials, each graded by a
hidden Godot test. Here every task is a pair: the same session with and without the plugin. It answers what the kit's own
programmes cannot, because others wrote the tasks and no answer fails on its length.

It is run by hand and costs money: the Token benchmark workflow, `programme: gamedevbench`, `tasks` a
range of the fixed order (`1-3`), `budget` in USD. Budgets above `maxCostUsd` in `comparison.json` are refused; raise it
only when the owner has approved a larger run.

## Rules

- The task order, the plugin's version (this commit), Claude Code's version, the effort and the time limit are fixed
  before a run. Changing any of them starts a new comparison; earlier sessions do not count towards it.
- The kit is not tuned on these tasks. No task text, answer or hidden test goes into this repository or a run's artifact,
  which holds only numbers per session.
- The plugin helps, or hurts, if the exact McNemar test on the pairs where only one arm passed gives p below 0.05. Anything
  else is "no difference shown", whatever the interval says.

## What can be spent

- With `auth: subscription` a run counts against the plan's usage limits, and with `auth: api-key` it is billed. The budget is
  counted at API list prices either way. All runs of one comparison should sign in the same way: the two may cache prompts
  for different times, which changes the prices.
- When the plan's limit is reached, three sessions fail and the run stops. Start the unfinished tasks again later.
- `budget` limits one run. Runs do not know of each other: add up `chargedUsd` and `reservedUsd` of the earlier ones'
  `summary.json` and give the next run what is left. The workflow runs one at a time and refuses a re-run.
- A pair starts only if the budget covers both sessions at their cap plus a margin for one long last turn, because Claude
  Code checks the cap between turns.
- A session's shell can see the credential and reach the API, as the harness sandboxes the program and not its tools. What a session
  spent that way would be in no count. For `api-key`, use a key made for the run, in a Console workspace with a spend limit at the
  approved amount: that is the only limit that holds whatever a session does.
- The sign-in check makes one small request that is not counted.

## What differs from the harness as published

`harness.patch` changes two files, for both arms alike except the first point:

- the plugin is loaded in one arm (its folder is mounted read-only in the sandbox);
- all skills on, so both arms get the same tools (the published setting would leave the plugin's skills off);
- Claude Code is the pinned version: the one the harness brings does not know the current models, and listed the plugin's
  skills without their descriptions;
- Claude Code's second sandbox, inside the harness's own, is off: with it Godot could not write its movies;
- PowerShell and `GODOT_BIN` are visible in the sandbox;
- a message may be larger than 1 MiB, which a picture the agent looks at can reach;
- each session has a spending cap, and tokens are counted once.

The time limit is 20 minutes, not 10. So the scores are not comparable with the public leaderboard, only with each other.

## Before any paid session

`Initialize-Harness.ps1` checks that every chosen task's solution passes its test and its starting project fails it, with up to
three tries each because a test can miss its moment on a busy machine, and
`standin.py` runs both arms in the real sandbox against a stand-in model: the skills arrive with their descriptions in one
arm only, the tools are the same, the kit's `test` and hooks work, and Godot takes a picture. Two tasks cannot pass on Linux,
one was not checked and one has an unreliable test; `comparison.json` leaves them out and says why.

## Several runs as one

```powershell
pwsh benchmark/gamedevbench/Invoke-GameDevBench.ps1 -Summarize run1/results.json,run2/results.json -OutputDir together
```

A session whose cost is unknown (it ran out of time) counts at its cap and margin against the budget and is left out of the mean cost.
A pair counts from the earliest run in which both its sessions ran properly; what the others cost still counts.
Runs with another plugin, harness, patch, session cap, Claude Code version, effort or time limit are refused as not one comparison.

## The result (2026-12-28)

No difference shown on either model in the tasks solved, and the plugin cost more.
Every usable task ran once with and once without the plugin on each model, 329 pairs per model, signed in with the
subscription token. Prices are API list prices as Claude Code reports them.

| Model | Passed without | Passed with | Only with | Only without | Difference in points (95%) | Exact p | Mean cost without / with | Median time without / with |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Haiku 5.5 | 201 | 193 | 14 | 22 | -2.4 (-6.0 to 1.2) | 0.24 | $0.019 / $0.025 | 75 s / 100 s |
| Sonnet 5.6 | 218 | 221 | 18 | 15 | +0.9 (-2.5 to 4.4) | 0.73 | $0.165 / $0.236 | 52 s / 75 s |

- With the plugin a session cost 35% more on Haiku and 42% more on Sonnet, and took 32% and 42% longer on average.
  Haiku's figure leaves out one session with the plugin that ran out of time and reported no cost; at its most, $1, it would be 50%.
- With as many tasks splitting as here, 329 pairs show a difference of about 5 points four times in five. A smaller one, either
  way, is not ruled out.
- Of 658 plugin sessions one called a skill. The Stop hook fired in all but one, and all but one ran the kit, 42 of them more often than
  the hook asked. So this measures the kit's check at the end, the check after each edit and the skills' descriptions in the context,
  hardly the skills themselves. The parts were not measured one by one.
- The tasks are small steps from GDScript tutorials on Godot 4.4.1, each solved in one session. They say nothing about C#, longer work on one
  game, exports or plans.
- The first 40 tasks were a pilot whose result was known before the rest was started. It counts here; without it Haiku
  passes 172 and 166 of 289, Sonnet 187 and 188.
- `task_0059` was left out before any session ran on it: its own solution passes the hidden test only sometimes.
- The plan's usage limit stopped the runs several times, so the sessions come from 16 runs. A pair with a broken session ran again whole:
  24 sessions without and 26 with the plugin did not run properly. Nine properly run halves of such pairs were dropped with them; two of
  those had passed and failed when run again, one in each arm, so keeping them would not change the difference. Five healthy
  pairs ran twice because of where a run was started again, and the earlier result counts; only Haiku's pair at position 14 came
  out differently the second time (it would make 192 with the plugin).
- 1,389 sessions ran in all. Those that reported a cost came to $151.07; 37 reported none, four of them in an earlier run that is
  not merged here.
- The pilot's sessions predate the patch's hash and the caps in `versions`, and the time each session
  started. These were added to their rows by hand before the summary, the time only as the order of the runs. Between them the patch
  changed only the size a message may have.
