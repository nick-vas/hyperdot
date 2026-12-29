# Flows that wait for a signal, find by text and show what went wrong

A flow is a JSON file that plays a scene: it presses buttons, waits and checks. Three outside tools (godot-e2e, godot-cli-control, gdharness) also drive a running game. We compared them with `flows` and took the three things `flows` lacks: waiting for a signal, finding a control by the text the player reads, and a picture of the screen at the moment a step fails. All three fit in the files the kit already has.

## Decision

| Idea | From | Status in Hyperdot | Decision |
|---|---|---|---|
| Wait for a property | godot-e2e | **exists**: `wait_until` with `timeout` | nothing to do |
| Real mouse clicks, refused when covered or hidden | godot-e2e | **exists**: `press` | nothing to do |
| Wait for a signal | godot-e2e, godot-cli-control | missing | add a `wait_signal` step |
| Find a control by its text | godot-e2e, gdharness | missing | accept `"text:Start"` where a node path goes |
| Screenshot on every failure | godot-e2e | missing; `shot -Flow` stops with no picture | `shot -Flow` takes one |
| Driving the game from outside (Python, MCP) | all three | the editor bridge covers it | do not adopt |

- On by default in the sense that the steps exist. A flow that does not use them behaves as before.
- **The editor bridge needs no change.** Hyperdot ships no bridge code: it registers third-party servers (`docs/mcp.md:7`). A feature for the bridge belongs in those projects.
- Not done: menu items of a `PopupMenu`, icon-only buttons, partial or fuzzy text matches, waiting for two signals at once.

## Today

| What | Where |
|---|---|
| Steps and their options | `ci/godot/tools/flow_player.gd:13` |
| One step, then its verbs in order | `_step` `:219`, `_do` `:240` |
| `wait_until` | `:338` |
| `shot` (a note when headless) | `:345` |
| Misspelled keys and conditions | `:374`, `:412`; the "did you mean" helpers `_closest` `:453` and `_slips` `:465` |
| Path to node | `_node` `:687` |
| Conditions | `_check` `:702` |
| A flow that checks nothing is a warning (`flow-without-check`) | `:133` |
| The headless runner | `ci/godot/lib/Runners.ps1:431` |
| `shot -Flow` | `ci/godot/tools/shot.gd:256`, failure line at `:288`; `ci/godot/lib/Measure.ps1:705`, `:853`, `:1115` |
| `shot -Flow` refuses a flow without a `shot` step | `Measure.ps1:730` |

Two weak spots follow from this. A flow that waits for an event must poll a property that shows it, and a short event can come and go between polls. A flow that fails says `no node Menu/Start`, and the reader has to guess what was on screen.

## Design

| File | Change |
|---|---|
| `ci/godot/tools/flow_player.gd` | `wait_signal`, `text:`, a counter of pictures (about 120 lines) |
| `ci/godot/tools/shot.gd` | a picture at the failure, or at the end (8 lines) |
| `ci/godot/lib/Measure.ps1` | mark the failure picture, name it in the message, drop the refusal at `:730` |
| `tests/flows-fixture/` | a menu scene and 15 flows |
| `tests/Test-Flows.ps1`, `tests/Test-ShotFlow.ps1` | the cases below |
| `.agents/skills/ui-flows/SKILL.md`, `docs/json.md` (`:77` and the `shot -Flow` paragraph near `:648`), `changelog.d/flows-signal-text.md` | the new steps and fields |

### The flow file

```json
{
  "scene": "res://menu.tscn",
  "steps": [
    { "press": "text:Start", "wait_signal": { "node": ".", "signal": "opened" }, "timeout": 120 },
    { "assert": { "node": "text:Level 1", "exists": true } },
    { "wait_until": { "node": "text:Loading", "exists": false } }
  ]
}
```

| Key | Meaning |
|---|---|
| `wait_signal: { "node", "signal" }` | passes when the node emits the signal. `node` defaults to `.`, the scene |
| `timeout` | frames, default 300, at most 3600, as for `wait_until` |
| `"text:<text>"` | the one visible control that shows exactly this text. For `press`, only buttons are searched. With `exists`, any number of them counts |

`text:` works in `press`, `set`, `call` and in the `node` of a condition. It cannot be mistaken for a path, because Godot does not allow `:` in a node name.

### `wait_signal`

**Listening starts when the step starts, before its other keys run; the wait itself happens where `wait_signal` is written.** The first half is the part that is easy to get wrong. A button often emits its signal during the click, so a listener added after the press misses it.

```gdscript
# in _step(), before the verbs run
var stop := Callable()
if step.has("wait_signal"):
	var listening: Variant = _listen(step["wait_signal"])   # a Callable that disconnects, or the text of a problem
	if listening is String:
		return listening
	stop = listening
```

- **Write the key that causes the signal before `wait_signal`.** Keys run in the order they are written, so `{ "wait_signal": …, "press": … }` would wait for a click that has not happened. That order is refused at once: `"press" comes after wait_signal, so it would run only once the signal had come: write it before wait_signal, or in a step of its own`. Only `wait`, `assert` and `wait_until` may follow it. Running `wait_signal` last whatever the order was the other choice; it would run an `assert` written after it too early.
- The failure message prints the step's keys sorted today (`flow_player.gd:144`). It has to print them as written, or the reader cannot see the wrong order (`JSON.stringify(step, "", false)`).
- The handler takes no arguments. For a signal that has some, connect with `.unbind(count)`, where `count` comes from `get_signal_list()`. Without it the connection fails at run time.
- Always disconnect at the end of the step, also when another verb failed. The press may have freed the node by then, so hold it with `weakref`: calling a lambda that captured a freed node is an engine error, and an engine error fails the flow.
- A signal from an earlier step is not remembered. The skill says so: put the press and the wait in one step.
- A node that does not exist when the step starts is an error. Wait for it first with `wait_until` and `exists`.
- It counts as a check, so it satisfies `flow-without-check`.

### `text:`

```gdscript
func _with_text(text: String, button: bool) -> Node     # the one control, or null and _no_text says why
func _shown_text(control: Control) -> String            # as the player reads it
```

`_shown_text` returns `get_parsed_text()` for a `RichTextLabel`, the raw text for `LineEdit` and `TextEdit`, and `control.atr(text)` for the rest, so a translated game is matched on the translation. Only controls with `is_visible_in_tree()` count.

A step that acts on a control, or reads a property of it, needs exactly one match. Otherwise it fails with what the reader needs:

```text
no button on screen shows "Strat" (there: "Start", "Quit", "Buy")
2 buttons on screen show "Buy": Shop/A/Buy, Shop/B/Buy; give the path of the one you mean
```

`exists` alone counts the matches instead: `true` needs one or more, `false` needs none. So `wait_until` with `"text:Loading"` and `exists: false` goes on waiting while two such labels are there, and an `assert` that fails lists them. The usual check that the parent exists is skipped for a text. A flow should prefer paths when the text is expected to change; the skill gives that rule.

### Pictures

The `flows` runner is headless and has no renderer, so it cannot take a picture. `shot -Flow` can. It gets two new pictures per flow:

| Picture | When | JSON |
|---|---|---|
| `<flow>.failed.png` | a step failed | an entry in `shots[]` with `failed: true` |
| `<flow>.end.png` | the flow passed and has no `shot` step | an ordinary entry in `shots[]` |

The second one removes the refusal of flows without a `shot` step. With it, any flow that fails in `test` can be given to `shot -Flow` as it is.

The error code stays `shot-flow-failed`. Its message gains one sentence: `What was on screen then: <path>.` No new code, no new parameter. When two flows in one call have the same file name, their pictures carry the folders too (`test-flows-sub-menu.failed.png`), or one would replace the other.

## Failure cases

| Case | Result |
|---|---|
| Misspelled signal | `. has no signal "openned"; did you mean "opened"?` |
| Misspelled key inside `wait_signal` | the step is refused, with the form it needs |
| `wait_signal` written before `press` or another key that acts | the step is refused, and the message says which order is right |
| Signal never comes | `. did not emit closed within 60 frames of the step's start` |
| The node is freed while waiting | the step waits until its timeout, then fails with the same text |
| The scene is gone when the flow fails | no picture is tried; the message says how many were kept |
| The game quits or crashes | as today; no failure picture, because nothing is left to draw |
| No display (CI on Linux) | `shot` needs one, as today (`xvfb-run`); `flows` does not |
| Windows | the same code; not run there |

## Tests

- `Test-Flows.ps1`: three good flows and twelve bad ones in `tests/flows-fixture/test/flows/text/`. Each bad flow must fail with its own reason: hidden control, wrong text, a label where a button is needed, two matches for a `press`, two for a property, two while `exists: false`, a text that never appears, misspelled signal, misspelled key, a signal from an earlier step, a timeout, and `wait_signal` before `press`. `good_gone` waits until two "Loading" labels, which go one after the other, are both gone, and then checks the game's own count. `good_freed` waits for a signal of a node that is freed in the same step.
- `Test-ShotFlow.ps1`: the failing flow (`broken/stops.flow.json`) now has two pictures, the last with `failed: true`; a flow without a `shot` step gives `none.end.png` instead of `invalid-arguments`.
- `Test-StrictWarnings.ps1` covers the changed tools without a change.
- Update the row of both tests in `docs/self-tests.md`. No new script, so no new row in `.github/scripts/job-patterns.json`.

## Proved so far

With a prototype in a copy of the kit, Godot 4.8.0 on Linux:

- The patch is in `prototypes/08-flows/hyperdot.patch`, with the menu scene, the 15 flows and the assertions for them.
- `Test-Flows.ps1` passes, all 127 checks. `good_gone`, `bad_order` and `good_freed` are what the first version got wrong: it took two matches for none, let the wrong order run into its timeout, and failed when the press freed the node that had just emitted.
- `Test-ShotFlow.ps1` passes with the two changed cases above, `Test-StrictWarnings.ps1` with the changed tools.
- A node that is freed while the step waits: the step ends at its timeout (run by hand, no flow in the patch).
- `shot -Flow` on a flow with two matching buttons gives a picture that shows the menu with both.

Not proved: Windows and macOS, a real game's flows, C# signals (they are ordinary Godot signals, but no fixture uses one).

About the tools we did not adopt: godot-e2e 1.3.0 passes all 177 of its tests and godot-cli-control all 815 unit tests on 4.8. They work. They would add Python or a second server for something `flows` does without either.

## Work plan

1. **S** `text:` with its flows and the skill text.
2. **S** `wait_signal` with its flows and the skill text, which must give the order.
3. **S** The two pictures, `Measure.ps1`, `docs/json.md`, `Test-ShotFlow.ps1`.

Each step is useful alone and leaves the kit green. Stop after step 1 or 2 if flows written by agents do not use the new keys.

## Open questions for the owner

1. Should a failing `flows` run take the picture itself when a display is there? **Recommendation:** no. It would start Godot a second time in every red run. Name the `shot -Flow` command in the skill's section on failures.
