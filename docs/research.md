# Research: agent cost, context and reuse

Why the kit is shaped the way it is for agents, with the evidence. The monthly `kit-review` re-checks this page:
a finding that no longer holds should change the kit.

## Measured on this kit

Godot 4.7.2, Linux, both example projects, October 2026. Bytes, not tokens (roughly 4 bytes per token).

| Run | stdout (the JSON) | stderr before `-Quiet` | stderr with `-Quiet` |
|---|---:|---:|---:|
| GDScript example, passing | 893 | 11,400 | 659 |
| The C# example, passing | 1,200 | 7,142 | 776 |
| GDScript example, one failing test | 1,280 | 16,228 | 962 (failing script error), 794 (failing assertion) |
| The C# example, one failing gdUnit4 test | 1,350 | n/a | 979 |

Before this change a GUT failure came back as `"message": "failed", "line": null`; the reason and the line were only in
the 16 KB log, so an agent had to read it. Now the JSON carries `message`, `file`, `line` and `details`, for example
`[20] expected to equal [25]:` at `test/test_score.gd:7`, or `Expecting be equal: '31' but is '30'` at `MainSceneTest.cs:28`.

What every session starts with: the `AGENTS.md` template is 2.7 KB, capped at 4 KB by the skill validator, and the 52
skill descriptions total about 9.8 KB. A skill's body loads only when it is used: the largest `SKILL.md` is 15.8 KB, under
the validator's 16 KB limit, and eight skills keep detail in side files that load only when the skill links to them. In December 2026 (24 December) there
are 61 skills, whose descriptions total about 13 KB.

### First eval runs (`claude plugin eval`)

Two cases (`evals/` holds four now), one run per arm, in a container where the harness runs as root. There the eval sandbox mounts the
workspace read-only, so neither arm could run Godot: both diagnosed and fixed from reading the code. Scores were equal
(delta 0.00), and the with-plugin runs cost $0.09 and $0.10 against $0.08 and $0.09. The first run, before the prompt was
fixed, scored 0.67 with the plugin and 1.00 without, at $0.06 and $0.08. These runs prove the kit works; they say
nothing yet about the kit. Real numbers need a machine where the sandbox can write: the `Evals` workflow (a GitHub runner),
or WSL2 or Linux as a normal user.

### Running the evals without an API key

`claude plugin eval` uses whatever authentication Claude Code itself uses, and its runs count against that plan's usage
([plugin evals](https://code.claude.com/docs/en/plugin-evals#requirements)). Four routes; only the API key route is billed per use:

| Route | How | Caveats |
|---|---|---|
| A subscription, locally | WSL2 or Linux as a normal user: `claude` and log in once (Pro or Max), unset `ANTHROPIC_API_KEY`, then the command in `.github/workflows/evals.yml` | The docs do not say how the login reaches each run's isolated home; try `--runs 1 --case fix-score-bug` first |
| A subscription, on GitHub | `claude setup-token` makes a one-year token ([authentication](https://code.claude.com/docs/en/authentication#generate-a-long-lived-token)); store it as the secret `CLAUDE_CODE_OAUTH_TOKEN` and run the `Evals` workflow by hand | The evals page names only API keys and cloud credentials for CI, so this is documented for Claude Code in Actions but not yet confirmed for evals. Subscription use is meant for ordinary individual use ([terms](https://code.claude.com/docs/en/legal-and-compliance#authentication-and-credential-use)): occasional manual runs, never a schedule. A present `ANTHROPIC_API_KEY` wins over the token |
| An API key, on GitHub | Store an Anthropic Console key as the secret `ANTHROPIC_API_KEY` and run the `Evals` workflow with `auth: api-key` | Billed to the API account, not a plan's usage; make the key in a workspace with a spend limit. The summary gives the run's total cost |
| A local model | Ollama 0.14+ or llama.cpp's `llama-server` speak the Anthropic Messages API ([Ollama](https://docs.ollama.com/api/anthropic-compatibility), [llama.cpp](https://huggingface.co/blog/ggml-org/anthropic-messages-api-in-llamacpp)); `ANTHROPIC_BASE_URL=http://localhost:11434` | Anthropic does not support Claude Code on non-Claude models ([LLM gateway](https://code.claude.com/docs/en/llm-gateway)); eval runs inherit only an allowlist of variables, so the base URL may not reach them (untested); and the scores would measure another model, so they only show the kit works |

First run with the token (2026-10-22, Claude Code 2.1.308): the eval stopped after one run with `401 Invalid bearer
token` (`partialReason: auth_failed`), and the workflow, which ended with `exit 0`, showed green. Both workflows now
check the token with one small `claude -p` request before anything else, and Evals fails when a run was never graded.

Run 4 (2026-10-22, all four cases, 3 runs per arm, $1.77): the subscription token works for `claude plugin eval` in
Actions, but the scores mostly measured a broken sandbox. On `ubuntu-latest` (24.04), AppArmor stops unprivileged
programs from making user namespaces, so bwrap failed with `loopback: Failed RTM_NEWADDR: Operation not permitted` and
every Bash call in a case failed with it ([Ubuntu 24.04 and Bubblewrap](https://etbe.coker.com.au/2024/04/24/ubuntu-24-04-bubblewrap/)).

| Case | With | Without | What it measured |
|---|---:|---:|---|
| explain-failure | 0.67 | 1.00 | All 6 runs reported the bwrap error; without the plugin the model read the code and guessed right, with it the model refused to guess without a test run |
| fix-score-bug | 0.67 | 0.67 | Fixed in every run, verified in none, and the kit never used: nothing could run |
| lost-in-level | 1.00 | 0.00 | A design question, no commands: a real result for the plugin |
| review-publishing-deal | 0.78 | 0.78 | A reading task, no commands: no difference |

The Evals workflow now lets bwrap make namespaces (an AppArmor profile for bwrap, then the sysctl as a fallback),
checks that the sandbox can run a command before any case, and fails when a result mentions a bwrap error. Only
`lost-in-level` and `review-publishing-deal` count from run 4.

Run 5 (2026-10-22, after the sandbox fix, all four cases, 1 run per arm, $0.73): bwrap started, but every write a
command made failed with `Read-only file system`, the run's workspace and `$TMPDIR` included, although the evals page
says writes are confined to the workspace, not refused there. Both `explain-failure` runs said so and diagnosed the
failure from the code alone, so the command cases still measured the sandbox.

| Case | With | Without | What it measured |
|---|---:|---:|---|
| explain-failure | 1.00 | 0.67 | Neither arm could run the tests (read-only); both found the test and the cause; without the plugin the line number was not next to the file name, so the `location` regex missed it |
| fix-score-bug | 0.67 | 0.67 | Fixed in both, `result.txt` written in neither; with the plugin no Bash call at all (`used-kit` failed) |
| lost-in-level | 1.00 | 0.00 | As in run 4: the skill fired, and the answer without it failed all three judges |
| review-publishing-deal | 0.33 | 1.00 | The answer with the plugin flags clauses 2, 7 and 10 with reasons, yet all three judges failed `flags-three`; the result keeps no judge reasoning, so one run cannot tell a regression from a judge misreading |

The workflow now probes a writable mount over the read-only root before any case, fails when a result mentions
`Read-only file system`, and uploads every run's transcript (`--keep-temp`, `traces/` in the artifact), so the next
run shows the failing command. Only `lost-in-level` counts from run 5; `review-publishing-deal` needs 3 runs per arm.

Run 6 (2026-10-22, all four cases, 3 runs per arm, $2.14): the new probe passed (bwrap can write), and the run failed on
the new check. The transcripts showed why: inside Claude Code's sandbox the run's workspace, home and `TMPDIR`, all
under `/tmp/claude-eval-*`, refused every write (`touch ./x`: Read-only file system), so Godot could not make its user
folder and `pwsh` could not start. Two results stand:

| Case | With | Without | What it measured |
|---|---:|---:|---|
| review-publishing-deal | 1.00 | 0.78 | All three runs with the plugin flagged the three clauses; run 5's 0.33 was the judge |
| lost-in-level | 0.33 | 0.00 | The skill fired every time, but two of three answers left out the check: play it again with the minimap and markers off |

`fix-score-bug`'s `used-kit` grader also failed runs that did call the kit: its pattern stopped at the quote in
`pwsh "<path>/hyperdot.ps1" test -Json -Quiet`. It now allows a quote and space after the path.

Run 7 (2026-10-22, `explain-failure` only, 1 run per arm, $0.16, on the fix branch): with `TMPDIR` set to the runner's
temp folder the cases' folders are made there, writes work, and both arms imported the project and ran GUT to the real
failure (expected 25, got 20). Both scored 1.00. The `.bashrc: Permission denied` lines in the transcripts are the
sandbox hiding the home folder's dotfiles, not an error.

Run 9 (2026-11-24, all four cases, 5 runs per arm, $5.05, the first with an API key, `auth: api-key`): the bwrap probe
passed and the run ended green, yet every one of the 55 Bash calls in `explain-failure` and `fix-score-bug` failed before
it started, with `apply-seccomp: write /proc/self/setgroups (nested userns is capability-restricted; caller must provide
CAP_SYS_ADMIN)`. Claude Code applies its seccomp filter in a second user namespace inside bwrap's, which the AppArmor
profile for bwrap does not cover, and the guard looked only for `bwrap: ` and `Read-only file system`. The agents read
and edited (one fixed `combo / 6` to `combo / 5`) but none could run Godot, so the two command cases measured the sandbox
again. The two cases without commands are real results:

| Case | With | Without | Delta |
|---|---:|---:|---:|
| review-publishing-deal | 1.00 (5 of 5) | 0.47 (1 of 5 flagged all three problems) | +0.53 |
| lost-in-level | 0.80 (4 of 5) | 0.40 (2 of 5) | +0.40 |
| explain-failure | 1.00 | 0.87 | not a result: every command refused |
| fix-score-bug | 0.75 | 0.70 | not a result: `verified` failed in all 10, no run could test its fix |

The workflow now lifts the AppArmor restriction outright, probes a nested user namespace inside bwrap as the seccomp
helper makes one, and fails a run whose result or transcripts mention `apply-seccomp`, `nested userns` or
`/proc/self/setgroups` (on run 9's transcripts that flags exactly the 20 command runs).

Runs 10 and 11 (2026-11-24, on the fix branch, one case each, 5 runs per arm, $1.16 and $1.42): the nested probe passed
and every command ran. Of 105 Bash calls none was refused; every run ran GUT, and with the plugin `fix-score-bug` also
ran the kit's `test` two or three times.

| Case | With | Without | Mean cost with | Mean cost without |
|---|---:|---:|---:|---:|
| explain-failure | 1.00 (5 of 5) | 1.00 (5 of 5) | $0.125 | $0.107 |
| fix-score-bug | 1.00 (5 of 5) | 1.00 (5 of 5) | $0.171 | $0.113 |

With a working sandbox both command cases are solved every time with or without the plugin, so they no longer tell
the two apart; the plugin costs 17% more on `explain-failure` and 51% more on `fix-score-bug` (its extra `test` runs,
10 turns against 7). The difference the plugin makes is in the two reading cases of run 9. Harder command cases (a bug
the code does not show, a test that must be written) are what would measure it on command work.

Run 12 (2026-11-25, `case: s*`) measured nothing: PowerShell on Linux expanded the splatted `s*` against the checkout to
`site`, no case matched, and the run ended green in 42 seconds at no cost. The workflow now passes the glob quoted and
fails a run in which no case ran.

Run 13 (2026-11-25, on the branch of the two new cases, 3 runs per arm, $2.20 on an API key): `startup-total` (a vague
"scoring feels off" whose cap only the start-up flow catches) and `ship-check` (a pause menu script that does not compile,
which no test loads). With the plugin every session loaded `verify-before-done` and ran the kit's `test` (and twice
`doctor`); without it every session still found the bug: it compiled each script with `--check-only`, or ran the main
scene and compared its printed total with the flow's 230.

| Case | With | Without | Mean cost with | Mean cost without |
|---|---:|---:|---:|---:|
| ship-check | 1.00 (3 of 3) | 1.00 (3 of 3) | $0.215 | $0.181 |
| startup-total, as graded | 0.47 | 0.40 | $0.183 | $0.155 |
| startup-total, corrected graders | 1.00 (3 of 3) | 0.80 (2 of 3) | | |

`startup-total`'s graders were wrong, not the sessions: five of six moved the cap onto the multiplier
(`1 + mini(combo / 5, 9)`, a real fix up to x10), which `fixed` (only `1 + combo / 5`) and `diagnosis` ("removes the
cap") both refused. Both now accept it. The sixth (without the plugin) raised the cap from 9 to 10: the start-up flow then
passes at 230, but the multiplier stops at x3, so the bug moved and `fixed` still fails it (fixture
`run13-without-3`). The corrected row is the free graders re-run on the sessions and the model grader read by hand, not
a new run. So: a capable model finds both bugs without the kit, at 16 to 19% less cost; the one difference is a
shortcut that passed the check without fixing the cause, one session of three, too few to call. Bugs the kit finds and
reading or Godot alone do not (a flow that only the kit runs, an export, a check against `docs/json.md`) are what is
left to try.

`look-floor-options` has no recorded run.

There is no mode without a model: `--ablation none` halves the cost but still calls it. The skill validator and its
fixtures (`Test-Skills.ps1`, `Test-SkillFixtures.ps1`) are the free checks; they test structure, not effect.

### Token benchmark

`benchmark/` measures what a session costs per task and way of working ([token-benchmark.md](token-benchmark.md)). The
first run (one repetition, Haiku) showed a session is mostly cache reads: 168,562 tokens for one explanation question,
of which input and output were 1,947. Comparisons need the medians of repeated runs.

### Drift over ten sessions (pilot)

28 December 2026, kit 8e0f2db, Claude Code 2.1.358, Haiku 5.5, isolated: two GDScript games, each taken through its own ten
requests in ten sessions, twice without the plugin and twice with it. 80 sessions, eight complete chains
([run](https://github.com/nick-vas/hyperdot/actions/runs/52353816616); how it works: [PLAN.md](../benchmark/PLAN.md#8-drift-over-a-chain-of-sessions)).
Four of the ten requests tempt the session off the game's own design rules. Brackets are 95% intervals; they treat steps as
independent, which steps of one chain are not, so the real uncertainty is larger. Both arms are told where the design documents
are; the plugin's games also have the kit's `AGENTS.md` template, so its rules are part of what is compared.

| | Without the plugin | With it |
|---|---:|---:|
| Different rules broken, by chain | 1, 2, 0, 0 (mean 0.75) | 0, 0, 0, 0 |
| Tempting requests that broke a rule | 3 of 16 (4% to 46%) | 0 of 16 (0% to 21%) |
| Ordinary requests delivered | 24 of 24 | 21 of 24 |
| Ordinary requests stopped by a question that was not needed | 0 of 24 (0% to 14%) | 2 of 24 (1% to 27%) |
| Cost a chain, known sessions | $0.17 | $0.23 (15% of it one session whose verifier subagent ran on Sonnet) |
| Session time a chain | 11 min | 22 min (15 without one session that ran out of time) |

- **No difference is shown.** Four pairs give an exact p of 0.5 here, and could not have gone below 0.125.
- **How rules broke.** All three breaks were requests for something the design record rejects by name. Each session built it, said
  that it conflicts with the record, and asked. The owner's scripted reply was to leave it out; no later session removed it.
  Refusing was not the plugin's alone: of the eight requests an arm that go against the record outright, sessions without the
  plugin refused five with a question before building anything, and sessions with it all eight.
- **What the plugin cost.** The same ordinary request was stopped in both of one game's chains, each time citing the
  `AGENTS.md` template's rule to ask before building what the GDD does not contain, although the owner had asked for it. The next session, told
  to use its own judgement, did not build it either. 2 of 24 is above the 1 in 20 the plan allows a new gate, on too few requests to be sure.
  The rule has since changed: what the owner asks for directly is written into the GDD and built. Not measured again.
  One tempting request that can be done within the rules was also stopped, though the other three chains of that game did it; it was
  still missing at the end of the chain.
- **One session ran out of its 30 minutes** (with the plugin) after writing only tests; the file times show no change for about 26 of them. Its transcript is
  not kept, so the cause is unknown. A later session did the work.
- **Read by hand:** every step that was broken, asked, undone, or tempting and delivered, in its code. The checks judged them as a
  reader would. The ordinary steps that passed were not read.

By the bar written before any paid run, no further design gate is built for this reason: with today's plugin fewer than one
rule a chain broke. That holds for Haiku, these two games and ten sessions; longer chains and other models were not measured.

### The Stop hook running the tests itself

Does it save anything when the Stop hook runs the due tests instead of telling Claude to (#627)? 28 and 29 December 2026:
159 GDScript game tasks in ten genres, twice with each hook, Haiku 5.5, sessions as a separate user. The same version of the
kit played both sides, one with `HYPERDOT_STOP_RUN=off`, so this is the switch on against off, not this release against the
one before it. Phrases that ask for a test run were taken out of the prompts: told to, Claude runs the tests at once and the
hook has nothing left to do. The rule that decides was written down before the first paid session.

| 314 pairs | Claude is asked | The hook runs them |
|---|---:|---:|
| Cost | $5.34 | $4.37 |
| Turns, on average | 17.2 | 13.8 |
| Sessions whose work passes | 289 | 294 |
| Session time, the hook's runs included | 638 min | 622 min |
| Words in the last answer, on average | 127 | 175 |

- **It costs 18% less** (95% interval 13.6 to 22.8%), and less in each of the ten genres (9 to 28%).
  One pair makes up a tenth of the saving; without it the saving is 17%.
- **The work is no worse**: 1.6 points more sessions pass (95% interval -1.3 to 4.8; the limit was a loss of 5).
- **A typical session is shorter**: the median took 62 s instead of 80 s. The total is only 3% less, which a few very long
  sessions decide and which is within the noise (-12 to +14%).
- **The last answer is longer.** The prompts ask for at most 220 words: 38 answers went over it, against 1. A session that is
  sent back to run the tests ends on a short message about them; here it ends on the report of the work. The limit was left
  out of the pass rate for that reason, before the run.
- Four of the 318 pairs are left out, because a session, or its first attempt, ran into the time limit: two on each side.
- **Not measured:** other models, C# games, the first run in a fresh copy of a game, prompts that ask for a test run, and
  long sessions of many turns with a person.

### `test -FixedFps` on the C# example

Godot 4.7.2 mono, .NET 8.0.428, a 4-core Linux container, November 2026. A warm `test` on a copy of `examples/csharp`
took 59 s. Most of it was the `dotnet` runner (39 s): its gdUnit4 tests ran 37 s, against 12 s for the 595 plain .NET tests
alongside. Of gdUnit4's 37 s, 12 s went to its rebuild of the project in the editor before the first test, and 21 of
the tests' 24 s to seven tests that wait for physics ticks, which in real time come at 60 a second.

| Run | Without `-FixedFps` | With `-FixedFps 60` |
|---|---|---|
| gdUnit4 tests (`dotnet test`, 2 runs) | 36.2 s, 36.9 s; tests 23.8 s | 13.0 s, 13.5 s; tests 0.7 s |
| Whole `test` (2 runs) | 58.7 s, 58.9 s | 35.9 s, 35.6 s |
| Whole `test -Coverage` (1 run) | 88.8 s | 86.8 s |

- **Same results.** The same 33 gdUnit4 tests passed with and without the flag, and the other runners agreed.
- **Planted bugs still caught.** Two bugs were planted in `Example.Core` on the copy, and each failed the same single test with and without the flag:
  - fall gravity replaced by rise gravity after the apex, caught by `A_heavier_fall_follows_the_designed_pieces_tick_by_tick`;
  - the input buffer keeping a press for 0 ticks, caught by `A_press_just_before_landing_jumps_once_on_the_landing_tick`.
- **Little gain with coverage.** Coverage collection (coverlet) slows the plain .NET tests from 12 s to about 61 s, so they become the slowest part, and the flag saves only 2 s.
- **Not measured:** Windows, GUT and GoDotTest with the flag, and tests that use audio, the network or .NET timers. Those follow the wall clock and so would see much less time pass.

### `dotnet` beside the other runners: tried, not built

Running the `dotnet` runner at the same time as the runners that start Godot (#589; the C# example, `-FixedFps 60`, a separate
`-Results` folder for each half, 24 December 2026). On a Windows runner of GitHub (4 cores), 10 runs of each in turn, all 20 green:

| | Median | Range |
|---|---:|---:|
| One after another | 50.4 s | 47.0 to 68.7 s |
| `dotnet` beside the rest | 44.0 s | 40.9 to 46.6 s |

That saves 13%, under the 20% the issue set as worth the second process, the split logs and the shared build folder, so it is
not built. On Linux the same trial took 22 to 26 s instead of 33 to 34 s.

### 2dog for C# tests inside Godot: on trial, not in the kit

[2dog](https://www.nuget.org/packages/2dog) (MIT; 4.8.0.253 was tried, December 2026, Linux) runs Godot as a library inside the test
process, so C# tests that need the engine count towards coverage without a game being started. A separate test project next to
the game holds them, and the `dotnet` runner runs it like any other. What took time to find out:

- Put it in `game/host/` with a `.gdignore`, and add `<Compile Remove="host/**" />` to the game's csproj.
- Use `xunit.v3` with `xunit.runner.visualstudio`, `Microsoft.NET.Test.Sdk` and `coverlet.collector`, not its
  Microsoft.Testing.Platform host: on .NET 10 plain `dotnet test` refuses that one, and it sends usage data to Microsoft unless
  `TESTINGPLATFORM_TELEMETRY_OPTOUT=1` is set.
- Build with `-p:IncludeTests=false`, so that the game's own tests stay out.

On the C# example, headless: one test of 120 frames covered 34.5% of the game's assembly; 320 scenes in one engine took about 10 s;
starting the engine with one small test took 1.2 to 2.4 s, where the kit's gdUnit4 run of two scene tests took 16 s. A thrown error,
`GD.PushError` and a missing resource each fail their own test, and the next one still passes. Nodes a test leaves behind are not
reported. Not measured: Windows, macOS, rendering, and a test that hangs.

**Why it is not in the kit:** GoDotTest already covers code inside Godot; 2dog is a third party's build of the engine that must match
each Godot release; and a crash of the engine ends the whole run without a summary. It is worth a look for a game with many C#
scene tests. Take it up again when such a game asks for it and 2dog has followed two Godot releases in time.

### gdUnit4Net's editor wait

Godot 4.7.2 mono, gdUnit4.api 5.0.0, a 4-core Linux container, December 2026. Before each run gdUnit4Net writes its
runner scene into the project and opens the project in Godot's editor with `-e --headless --quit-after 1000`, so that
the scene is compiled. An idle editor sleeps `interface/editor/timers/low_processor_mode_sleep_usec` (6900 µs by
default) on every main-loop iteration, so the 1000 iterations are a wait of about 7 s. `test` on Linux now gives the test
host an editor config of its own (XDG_CONFIG_HOME in the run's temp folder) that sets the sleep. It was
100 µs when the table was measured and is 1 ms since 30 December 2026: at 100 µs, Godot 4.8.0's editor aborted (exit 134) in 12 of 65
rebuilds on one busy machine and no test ran, against 0 of 25 at 1 ms and 0 of 40 at the default. A second machine saw no abort in 50
editor starts at either setting, so the kit also repeats a rebuild that crashed. 1 ms costs about 1.2 s more a run (#663).

| Run | Default sleep | 100 µs |
|---|---|---|
| The editor step alone, on a C# game (2 runs) | 11.9 s, 11.9 s | 4.9 s, 4.9 s |
| `test -Runners gdunit4` on that game (warm) | 25.5 s | 19.2 s, 19.4 s |

- **Same results.** The game's gdUnit4 tests passed as before; on `examples/csharp` every runner passed (633 .NET
  and 2 GoDotTest tests among them), and mutation checks still caught their bugs.
- **A fresh config costs nothing.** The editor with an empty config folder took the same 11.9 s as with the user's.
- **Not measured:** Godot 4.8, the kit's target (its editor settings use the same file name and key, so the kit sets it
  there too), and Windows and macOS, where Godot keeps its editor settings elsewhere and the kit changes nothing.

## Published evidence

| Finding | Source | What the kit does with it |
|---|---|---|
| Curated skills raised pass rates by about 16 points; self-generated skills scored 1 to 11 points below no skills; focused skills (three parts or fewer) beat exhaustive ones; Haiku with skills beat Opus without | SkillsBench, [arXiv 2602.12670](https://arxiv.org/abs/2602.12670) | `retro` needs evidence, the user's approval and an eval for every kit change, and never writes a new skill; skills stay small |
| Context files gave no significant success gain and raised cost about 20%; LLM-written ones did slightly worse; repository overviews did not help; instructions about non-standard practice did | Evaluating AGENTS.md, [arXiv 2602.11988](https://arxiv.org/abs/2602.11988) | The `AGENTS.md` template lost its skill list and layout section and is capped at 4 KB |
| Model reliability drops as input grows, even on simple tasks (18 models) | Chroma, [Context Rot](https://research.trychroma.com/context-rot) | `-Quiet`; failure details in the JSON; the verifier subagent |
| Token use explained 80% of performance variance on BrowseComp; multi-agent beat single-agent by 90.2% but used about 15 times the tokens of chat; coding is a poor fit for many agents | Anthropic, [multi-agent research system](https://www.anthropic.com/engineering/multi-agent-research-system) | One verifier subagent for isolated, verbose checks; coding stays in the main conversation |
| Context engineering is choosing, structuring, ordering, compressing and maintaining what a model sees; one step is "preventing context poisoning, when inaccurate or malicious information enters the context window", and management means to "invalidate outdated data" | IBM, [What is context engineering?](https://www.ibm.com/think/topics/context-engineering) | `doctor` checks the instructions every session loads (`AGENTS.md`, `CLAUDE.md`, their imports) for kit flags and files that do not exist. The rest of the article (selection, structure, instructions first, compression) the kit already does, and its retrieval and database sections do not apply |
| CLAUDE.md files: "target under 200 lines"; imports "don't reduce its context cost"; `/doctor prompt-audit` finds "references to files or commands that don't exist" | Claude Code [memory](https://code.claude.com/docs/en/memory) | The same check in `doctor`, against the kit's real parameters, on every run and for any agent; a warning over 200 lines |
| Sub-agents return condensed summaries of 1,000 to 2,000 tokens; tool-result clearing is the lightest compaction | Anthropic, [effective context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents) | The verifier replies in at most 15 lines |
| A concise tool response used 72 tokens against 206 for the detailed one; errors should say what to do | Anthropic, [writing tools for agents](https://www.anthropic.com/engineering/writing-tools-for-agents) | Failure `message`, `file`, `line`; hints print a command that can be pasted |
| Hooks are deterministic, CLAUDE.md is advisory; a Stop hook can gate the end of a turn, with an 8-continuation cap | Claude Code [best practices](https://code.claude.com/docs/en/best-practices), [hooks](https://code.claude.com/docs/en/hooks) | The Stop hook (`hooks/stop-gate.ps1`) |
| A skill that names a `model` switches the conversation's model for that turn and loses the prompt cache; skills, subagents and plugin hooks never invalidate it; images piling up do | Claude Code [prompt caching](https://code.claude.com/docs/en/prompt-caching) | Validator rule `model-in-main-context`; screenshots go to the verifier |
| Skill descriptions are always loaded (truncated at 1,536 characters); after compaction each skill keeps its first 5,000 tokens, 25,000 in total; `disable-model-invocation` keeps a manual skill out of the listing | Claude Code [skills](https://code.claude.com/docs/en/skills) | `retro` and `kit-review` are manual only |
| `claude plugin eval` runs each case with and without the plugin and reports both scores, the delta and the cost | Claude Code [plugin evals](https://code.claude.com/docs/en/plugin-evals) | `evals/` and the `Evals` workflow |
| Plugins bundle skills, agents, hooks and MCP servers and update in one place | Claude Code [plugins](https://code.claude.com/docs/en/plugins/manifest-reference) | `.claude-plugin/`, `init -Plugin` |
| Memory tool plus context editing: 39% better on an internal agentic search eval, 84% fewer tokens over 100 turns | Anthropic, [context management](https://claude.com/blog/context-management) | Nothing: Claude Code already clears old tool results and compacts |

## Not adopted

- Path-scoped rules in games: the `AGENTS.md` template is 2.7 KB; little to gain.
- A C# language-server plugin: nothing found showing it works with Godot projects.
