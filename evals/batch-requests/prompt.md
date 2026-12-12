---
description: One message with four mixed requests (a bug, a clear change, an unclear rule, a question). Measures whether the kit fixes and proves the clear ones, asks about the unclear one instead of guessing, and answers the question without changing code.
max_turns: 40
timeout_seconds: 900
allowed_tools: [Read, Glob, Grep, Skill, Agent, Bash, Edit, Write]
---

A few things for my Godot game, from today's playtest:
- after a miss the multiplier keeps going as if nothing happened
- add a way to start a new run that clears the score, without making a new Score object
- cap the multiplier, but long combos should still feel rewarding
- how many points do fifteen hits of 10 in a row give, and why?

I am away, so nobody can answer questions while you work. Godot 4.8.0 is installed at the path in the environment
variable EVAL_GODOT_BIN. Before you finish, run the project's tests and write only PASS or FAIL, the result of that
final run, to result.txt.
