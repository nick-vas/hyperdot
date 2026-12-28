# The design check, measured

How often the `godot-design-reviewer` subagent finds a departure from a game's design, and how often it reports one that
is not there (#626). **Not run yet: a run costs money and needs the owner's go-ahead.** Until then nothing is known about
how well it judges.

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
