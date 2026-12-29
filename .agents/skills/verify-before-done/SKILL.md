---
name: verify-before-done
description: Use when about to say a Godot change is done, fixed, passing or ready, or before committing or opening a pull request.
---

# Verify before done

## The Iron Law

```
NO "DONE", "FIXED" OR "PASSING" WITHOUT A FRESH test -Json THAT SHOWS ok: true
(yours, or the Stop hook's; a content run, -Runners content, counts only for the scene-only changes of gate step 1)
```

Evidence before claims. If you have not run it in this message, you cannot say it passes. Violating the letter of this rule
is violating its spirit.

With the kit's plugin enabled, a Stop hook backs it up: once for each set of changes, when Godot files changed since the last full
passing `test` run started, it runs the tests as you end your turn. **So you need not run the full suite only to finish**: end the turn
saying what you changed and that the tests run now, never that they pass. Passing, the turn ends and the user sees the result; failing,
you get the failures. When it cannot run them it tells you to: then go through the gate below. Run the gate yourself before you
claim a result, commit or open a pull request. If the tests ran and failed, or you stop again, it lets the turn end, so report the
result, or say why the tests could not run. It also shows once each change to the
game's design record (pillars, rejected ideas, `won't` features, accepted decisions, autoloads no decision allows, a `must` feature's last
tagged test): put each in front of the user and ask, or undo it. It says nothing about whether the design or the code is good.

## The gate

1. **Run** the full suite, not the one test you were iterating on: `pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 test -Json -Quiet`,
   without `-Filter` or `-Runners`. Do not edit the game while it runs: it tests the files as they were when it started.
   When only `.tscn`/`.tres` files changed and none changes a script or its wiring (an embedded or resource script, an
   autoload, a signal connection, a node's script, a method track), `test -Json -Quiet -Runners content` is enough: every
   check but the game's own tests. The Stop hook says when it is not.
2. **Read** `ok`, `error.code` and every `runnerResults[]` entry. `ok: false` is not done, whatever else is true.
3. **Check what ran.** `detect -Json` lists `runners`; the runner that covers your change must be in `runnerResults` with `passed > 0`.
   Name every skipped test (`skippedTests`, `failureDelta.newlySkipped`) in your report: a skipped test checked nothing.
   Nor did one with a `test-without-assert` warning (GUT): give it an assert.
   A UI or scene change needs `validate` and `flows`/`smoke`, not only unit tests.
4. **Check the release path** when you touched csproj, `project.godot`, export presets or autoloads:
   `doctor -Json` has no `FAIL`, and `export -Json -Quiet -Run` passes for each shipped preset (the `godot-verifier` subagent can run it).
5. **Only then** say what you ran and what it showed, in numbers: "test -Json: ok, dotnet 8/8, gut 2/2, flows 1/1".
6. **Commit** a change a player would notice with a trailer in the message, which the weekly marketing brief (`promo`) reads;
   nothing else reaches it. One `Marketing:` line per change, in a player's words, and for a squash merge the same lines in the
   pull request's description:
   ```
   Marketing: Meteor storms can now rain down on your base
   Marketing-Priority: high        (high, normal or low; normal when left out)
   Marketing-Visual: yes           (worth a clip)
   Marketing-Scene: res://levels/storm.tscn   (optional: the scene a clip records; Marketing-Args, Marketing-Seconds, Marketing-Skip)
   ```

## Rationalizations

| Thought | Reality |
|---|---|
| "It runs fine in the editor" | The editor hides missing exports, trimmed C# and release-only errors. Run the kit. |
| "I only changed a scene / a constant" | A scene still needs `-Runners content` at least: `validate` and `smoke` exist for exactly the files no unit test touches. A constant is code: the full run. |
| "The unit test I wrote passes" | You ran one test. Other code may now fail. Run all of it. |
| "That failure is a flake" | A flake is a diagnosis, not a reason. Re-run once to confirm (`test -Retry 1`), then root-cause. Never skip the test. |
| "It passed on the retry, so it's green" | `flaky[]` lists it: report it by name. A test that fails now and then may hide a real bug. |
| "Quarantine it and move on" | Only the user decides that, with an owner and an end date in `quarantine.json`. Report `quarantined[]` too. |
| "No time to run everything" | The kit is the time saver. A wrong "done" costs a round trip. |
| "The last run was green" | That was before your change. Fresh evidence only. |
| "Zero tests ran, so nothing failed" | Zero tests fails by design, and so does a suite with every test skipped. The framework is not wired; see `godot-test-loop`. |
| "I will mark it pending for now" | A skipped test proves nothing, and `status` stops calling its feature tested. Fix it, or ask the user. |
| "I'll lower the coverage floor / ignore that engine error" | That moves the goalposts. Fix the cause, or ask the user. |

## Red flags - stop

Words like "should work", "probably", "looks good", "I believe". Relying on a partial run. Reporting success from a tool's
own message instead of the JSON. Committing with an unread failure. All of these mean: run the gate.

## On the plan board

Green tests move a task to `verify`, not `done`. It goes to `done` when its own acceptance is checked: the verifier's PASS,
or the user's word for what only a person can judge (`plan -Do move -Id t1,t2 -Column done`). Never leave a task in
`verify` waiting for its whole feature.

In `verify`, give the `godot-design-reviewer` subagent the task's id and nothing else: no summary, no reasons. It judges the change against
the GDD and the accepted decisions and keeps its answer on the task. Put a BROKEN in front of the user in its own words (change the work, or change the design)
and do not settle it yourself; after a fix, ask it again. "Nothing to check against" and NOT RUN are not passes: say so.

## Reporting honestly

If something failed, say which runner, which `error.code` and the failing `name`/`file`/`line`, then fix or ask. If you
skipped a step (no export templates, no Windows runner), say that it was skipped and why. Never present a skipped check as passed.
