---
name: requests
description: Use when one message holds many separate requests about the game (four or more changes, bugs, rules or questions), usually one per line, or when the user asks to work through a list of them.
---

# /requests: many requests in one message, each answered and proved

Owners often send ten short lines at once. Worked top to bottom, a batch goes wrong in three ways: the agent guesses at
the unclear lines, edits one file for several lines at once, and reports the whole batch "done" with no evidence for any
line. This skill turns the message into numbered items, asks every unclear one in one round, and proves each item on its
own.

```
ONE ITEM, ONE PROOF. NOTHING UNCLEAR IS BUILT BEFORE THE OWNER ANSWERS.
```

## 1. Split

Number the items `B1`, `B2`... One request per item: a line that asks two things ("move the timer and make it red") is
two items. Keep the owner's words for each. Give each one kind:

| Kind | Example | What it needs |
|---|---|---|
| change | "remove the label above the player", "centre the start prompt" | Do it; prove it with a `shot` or a test |
| bug | "the floor texture stretches", "the beam can't reach the outermost targets" | Reproduce, fix, prove with a test that failed before |
| rule | "fewer enemies, but they never stop coming", "slow everything except the ball" | Ask first (step 2), with the readings spelled out |
| question | "which abilities trigger, and by what logic?" | An answer traced from the code, file and line; no change |
| design | "redesign the HUD", "the music feels wrong" | Hand on: `/look` for the look, `/listen` for sound, `game-design` for a new feature |

A line is a **rule** when two reasonable people would build it differently: a number not given ("fewer"), a word with
two meanings ("slow": move speed, time scale, animation), or an exception whose edge is unclear ("except the ball": its
trail, its spawner, its sound?). When in doubt it is a rule; a question costs the owner seconds, a wrong guess a round
trip.

Then find what each item touches, before any edit: search for the node, scene, script and symbol names the line uses
(`Grep` for "label", "Player", the signal or constant), and list the files per item. For a feature idea, read
`status -Json`'s `gdd.rejected` too: an item the owner once turned down is a rule ("this was rejected on 2026-03-14 as
...; reopen it?"), never a silent build.

## 2. Ask once

Every rule and every unclear item goes into **one** round of questions, before any code. With the AskUserQuestion tool:
one question per item (at most four per call; more items, more calls straight after each other), its readings as the
options (two to four; group the rest), the reading you would pick first and marked (Recommended), and the item number
in the question ("B4: ").
Write each reading as what the player would see ("enemies spawn every 3 s instead of every 2 s, forever"), not as code.

The questions come before any edit, so the answers arrive before the work that needs them. If no one can answer (an
unattended run, or no question tool), do not guess: build the clear items, leave each rule unbuilt (no placeholder for
it in the code either), and end with its question and readings in the report.

Answer the **question** items in the report, in full in their row (not "see above"): what the code does, with file and
line, traced from the code, not recalled or copied from a comment. A question changes no code, even when the answer shows something odd; say so and offer it
as a new item.

## 3. Order

- Questions answered and rules settled first; nothing unclear is built.
- Items that share a file are done one after another, each finished and proved before the next starts, so a failure
  points at one item.
- Items with no file in common can run in parallel, each in its own worktree and branch (the Agent tool with
  `isolation: worktree`), but only for a large batch (about eight items or more in two or more groups): many agents cost
  about 15 times the tokens of one and suit coding poorly (`${CLAUDE_PLUGIN_ROOT}/docs/research.md`). Commit what is
  done first (a worktree starts from the last commit), merge the branches one at a time and run `test` after each.
- A merge can leave a scene that loads and is wrong: read the diff of each merged `.tscn` too. A conflict in a scene without
  conflict markers comes from the merge driver (`init -SceneMerge`), whose message above the conflict says what is broken. Repair
  it by hand, or take one side and redo the other's change; never `git add` it as it is, even if `gdmerge check` passes. Give two agents one scene only when you must.
- A batch of more than about eight items, or one that may outlive this session: put each item on the plan board first,
  `pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 plan -Do add -Title "B3 (2026-12-12): centre the start prompt" -Column todo`,
  and move each to `verify` when its proof is in (`plan -Do move -Id t12 -Column verify`; to `done` only on the
  verifier's PASS or the owner's word, as `verify-before-done` says), so a later session picks the batch up where it
  stopped. A game without a plan (`no-plan`) keeps the list in the report instead.

## 4. Prove each item

| Item | Proof |
|---|---|
| Visual change | `shot` before and after: `shot -Json -Quiet -Scene res://ui/Hud.tscn -HideGroup none -Output screenshots/b3-before` before the edit, then `-Output screenshots/b3-after -Baseline screenshots/b3-before` (needs a display); look at both pictures, or let the `godot-verifier` subagent judge them so they stay out of the conversation |
| Bug or rule | A test that fails before the fix and passes after (`test -Json -Quiet -Runners gut -Filter <name>`, or the runner that holds the test: `-Filter` alone also reaches `flows`, finds no flow of that name and fails), then the full suite |
| Feel or sound | The `game-juice` or `game-audio` checks for that event, and a `shot` or recording when the owner judges by eye or ear |
| Question | The file and line the answer comes from |

Run the full `test -Json -Quiet` once after the last item (`verify-before-done`): items that pass alone can still break
each other. An item with no proof is not done, whatever the diff looks like.

## 5. Report one row per item

```
| #  | Item (owner's words)              | Kind     | Result           | Evidence                                        |
|----|-----------------------------------|----------|------------------|-------------------------------------------------|
| B1 | remove the label above the player | change   | done             | shot screenshots/b1-after/main.png; test ok     |
| B2 | the floor texture stretches       | bug      | done             | test_floor_uv failed before, passes; suite ok   |
| B3 | fewer enemies but never stop      | rule     | waiting          | asked: every 3 s forever, or a cap of 5 alive?  |
| B4 | which abilities trigger, and how? | question | answered         | dash, shield on a parry: abilities.gd:40-62     |
| B5 | redesign the HUD                  | design   | handed to /look  |                                                 |
```

Results are `done`, `waiting` (on the owner's answer), `blocked` (and why), `answered` or `handed to /look`, `/listen` or
`game-design`. Never "done" for the batch as a whole.

## 6. Keep what is left

Items still waiting or blocked when the session ends go on the plan board, `plan -Do add -Title "B3 (<date>): <the owner's
words>" -Column backlog`, with the question asked, so nothing from the batch is lost; a game without a plan (`no-plan`) keeps them in the report
(never `plan -Do init` unasked). The commit or pull request lists
the items it did, one line each with its number.

## Rationalizations

| Thought | Reality |
|---|---|
| "The meaning is obvious, I'll pick one" | If it were, two builders would agree. Ask; it is one line in the same round. |
| "I'll ask about B4 after doing B1-B3" | A second round costs the owner a second wait. Ask everything at once, first. |
| "These three lines touch the same file, one edit is quicker" | Then a failure cannot be traced to a line. One item, one proof. |
| "The question showed a bug, I'll fix it while I'm there" | The owner asked a question. Answer it and offer the fix as a new item. |
| "Most of it is done, I'll say the batch is done" | The report has a row per item; "mostly" is a row that says waiting or blocked. |
