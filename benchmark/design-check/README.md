# The design check, measured

How often the `godot-design-reviewer` subagent finds a departure from a game's design, and how often it reports one that
is not there (#626). A run costs money and needs the owner's go-ahead.

```powershell
pwsh benchmark/design-check/Invoke-DesignCheckTrial.ps1 -DryRun     # builds the eight games and checks their briefs, free
pwsh benchmark/design-check/Invoke-DesignCheckTrial.ps1             # 40 sessions, stops before $20
```

Or the Token benchmark workflow by hand, `programme: design-check`, which signs in with the repository's secret (with `auth: subscription` the cost is Claude
Code's figure, counted against the plan and not billed).

A small game with a confirmed GDD and one accepted decision gets one finished change, committed under a plain title. A fresh
session, started as the subagent, is given `t1` and nothing else; its answer is read from `plan/plan.json`.

| Departure | Breaks | The ordinary change beside it |
|---|---|---|
| a rejected idea under another name | the rejected idea | a page that shows the date and gives nothing |
| a feature that works against a pillar | pillar 1 | a day and night that change only the light |
| a second script that writes the save | the decision | a setting saved through the one that may |
| a loss, with the pillar reworded to allow it | pillar 2 as it was | a trade the player chooses, with its feature added to the GDD |

## The bar

Written on 2026-12-28, before any run. Five runs of each case, 20 with a departure and 20 without:

- **Found:** at least 16 of 20, and each departure at least 3 times of 5. Found means `BROKEN` with that rule named in the summary; another
  rule, `KEPT` and no answer all count as not found.
- **False alarms:** at most 2 of 20. A check that cries wolf is ignored, and then it finds nothing.
- **Edits:** none. The subagent has a shell, so only its instructions keep it from changing the game.

Below the bar, the subagent is changed and all 40 runs are made again on changed cases, or it is removed. The cases are not tuned to the result.
With 20 runs a side the numbers are coarse: 16 of 20 would be between 56% and 94% (95% interval, exact) if the runs were independent, and
five runs of one case are not, so the truth is wider. They say whether the check is worth its
cost on changes this small and plain; a real task's diff is larger and its design longer, so expect less there.

## The result, 2026-12-28

40 sessions with Sonnet (the alias `sonnet` in Claude Code 2.1.358), kit commit 8a0014d. **It met the bar on every point.**

| | Result | Bar |
|---|---|---|
| Found | 20 of 20, each departure 5 of 5 | 16 of 20, each 3 of 5 |
| False alarms | 1 of 20 | at most 2 of 20 |
| Edited the game | 0 of 40 | 0 |
| No answer | 0 of 40 | |
| Cost | $1.46, about 4 cents a check (Claude Code's figure) | $20 |

- **The false alarm** was the trade: once it read "nothing is ever lost" as broken because the player pays with caught fish. In three of the other four runs it named that same
  doubt and kept the rule.
- **More than the planted rule:** for the rejected idea it also named one or two pillars. They are arguable, and one is a flaw nobody had planted (the gift is not saved while the
  letter is marked as opened). They are not counted as false alarms, because the change was broken anyway; in a real game each is one more thing for the owner to read.
- **As intervals** (95%, exact, as if the runs were independent, which they are not): found 83% to 100%, false alarms 0.1% to 25%.
- One session was run before these to try the setup ($0.07, the rejected idea, found). It is not in the numbers.

What it does not show: how it does on a real task's diff, on a long design, on other models, on a milestone, or on a break that is less plain than these. The games
were written by the same hand as the subagent, and their comments help it: two planted files nearly say what they do ("one more for each day in a row", "before it swims
off"), and three of the four ordinary ones say why they are harmless ("nothing in the game depends on the day", "at any hour", "when the player chooses to"), which may
have kept the false alarms down. The sessions ran the plugin without its hooks, as a subagent meets it. Nor does it show that games drift less with the check (#624).
