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
  else is "no difference shown", whatever the interval says. Forty tasks are too few to decide it unless the difference is large.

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

`Initialize-Harness.ps1` checks that every chosen task's solution passes its test and its starting project fails it, and
`standin.py` runs both arms in the real sandbox against a stand-in model: the skills arrive with their descriptions in one
arm only, the tools are the same, the kit's `test` and hooks work, and Godot takes a picture. Two tasks cannot pass on Linux
and one was not checked; `comparison.json` leaves them out and says why.

## Several runs as one

```powershell
pwsh benchmark/gamedevbench/Invoke-GameDevBench.ps1 -Summarize run1/results.json,run2/results.json -OutputDir together
```

A session whose cost is unknown (it ran out of time) counts at its cap and margin against the budget and is left out of the mean cost.
A pair counts from the earliest run in which both its sessions ran properly; what the others cost still counts.
Runs with another plugin, harness, patch, session cap, Claude Code version, effort or time limit are refused as not one comparison.

## The pilot (2026-12-26)

The first 40 tasks, signed in with the subscription token; prices are API list prices as Claude Code reports them.

| Model | Passed without | Passed with | Only with | Only without | Difference in points (95%) | Exact p | Mean cost without / with | Mean time without / with |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Haiku 5.5 | 29 | 27 | 2 | 4 | -5.0 (-17.0 to 7.5) | 0.69 | $0.021 / $0.032 | 107 s / 160 s |
| Sonnet 5.6 | 31 | 33 | 3 | 1 | +5.0 (-5.6 to 15.1) | 0.63 | $0.169 / $0.245 | 95 s / 134 s |

- No difference shown on either model. The plugin raised the cost by 48% (Haiku) and 45% (Sonnet).
- No session called a skill. The Stop hook fired in all 80 plugin sessions, and all 80 ran the kit, all but three no more often
  than the hook asked. What else the plugin did, the check after each edit and the skills' descriptions in the context, was
  not measured on its own.
- With as many tasks splitting as here, 330 tasks would show a difference of about 5 points (Sonnet) or 6 (Haiku) four times in five.
- Sessions of known cost, 162 of them, came to $18.70. Eight more were stopped by faults of the runner since fixed and reported
  no cost: four at task 13, and four in an earlier run that is not merged here. With those at their maximum it is $35.70.
- Haiku's pair at position 14 ran twice, because the run was started again from position 13. The earlier result counts; with the
  later one 26 would have passed with the plugin.
- These sessions predate the patch's hash and the caps in `versions`; between them the patch changed only the size a message may have.
