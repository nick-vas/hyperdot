---
name: ui-flows
description: Use when a Godot change affects menus, HUD, scene flow, tutorials or player input.
---

# UI flows

A flow is a small JSON script that boots a scene in the real engine, headless, then presses buttons, sends input
actions, waits, and asserts on node properties. It fills the gap between unit tests (no scene) and `smoke` (no assertions).
Any genre: it only needs nodes and the Input Map.

```powershell
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 test -Json -Quiet -Runners flows                      # all flows
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 test -Json -Quiet -Runners flows -Filter main_menu   # flows whose path contains the text
```

Put files anywhere outside `addons/`, named `*.flow.json` (convention: `test/flows/`). `detect` lists `flows` once one exists.

## Format

```json
{
  "scene": "res://scenes/MainMenu.tscn",
  "seed": 42,
  "steps": [
    { "wait": 5 },
    { "press": "Buttons/Start" },
    { "wait_until": { "node": "Hud/Score", "prop": "visible", "equals": true }, "timeout": 120 },
    { "action": "ui_accept", "hold": 3 },
    { "assert": { "node": "Hud/Score", "prop": "text", "equals": "0" } }
  ]
}
```

| Step | Does |
|---|---|
| `wait: N` | N physics frames; the runner draws one frame per physics frame, so an action sent before a wait is handled before the step after it |
| `press: "path"`, `force` | clicks a `BaseButton` at its centre, as a player would; fails when that does not press it (hidden, disabled, covered, scrolled away, off the window). `"force": true` only emits `pressed`, whatever the button's state |
| `action: "name"`, `hold`, `strength` | presses an Input Map action for `hold` frames (default 1), then releases |
| `hold: "name"`, `strength` | presses an action and keeps it held while later steps run |
| `release: "name"` | releases an action a `hold` step pressed |
| `resize: [width, height]` | resizes the window, as a phone rotation or a window drag does |
| `set: "path"`, `prop`, `value` | sets a property (`prop` may be `a:b` sub-paths) |
| `call: "path"`, `method`, `args` | calls a method |
| `assert: {...}` | condition now |
| `wait_until: {...}`, `timeout` | condition within `timeout` frames (default 300, at most 3600) |
| `wait_signal: { "node", "signal" }`, `timeout` | the node (`.`, the scene, if not given) emits the signal, at the latest `timeout` frames after the step's other keys have run. It listens before they run, so put what causes the signal in the same step, before it: `{ "press": "Start", "wait_signal": { "signal": "opened" } }`. A signal from an earlier step is not remembered |
| `shot: "name"` | a picture, `name.png`, when `shot -Flow` plays the flow; the headless runner goes on without one and logs a note |

`"text:Start"` in place of a node's path (`press`, `set`, `call`, `node`) is the one visible control that shows exactly this text, as the
player reads it (translated, in capitals when the label writes them, a field's hint too; not faded out); `press` looks at buttons only. No match, or more than one, fails and names what is there; with `exists`, any
number counts. Prefer a path when the text may change, and when the flow is played in several languages (`shot -Locale`).

Condition: `node` (path from the scene root, `.` for the root, or absolute `/root/...`), `prop` and one or more of `equals`, `not_equals`,
`gt`, `ge`, `lt`, `le`, `contains`, which must all hold (`"gt": 0, "lt": 10`); or `node` with `exists: true|false`. A vector, colour or
rectangle compares with a list of its numbers (`"equals": [3, 4]`), and `set` takes one. `contains` finds a piece of a text (`12` in `12 coins`; `"1.0"` in quotes),
a whole member of a list (`"contains": "key"` is not met by `["monkey"]`) or a key of a dictionary. `seed`, a whole number, fixes the random generator so a flow is repeatable.

Nothing a step says is ignored: steps written in one object run in the order they are written (`{ "press": "Buttons/Start", "assert": {...} }`;
only `shot` stands alone, and a step that comes twice, such as assert, press, assert, needs an object of its own), and a key the step does not take fails with the nearest one (`action takes no "holdd"; did you mean "hold"?`).
`name`, `note`, `comment`, `description` and keys starting with `_`, `/` or `$` are yours to write in, and so is any other key at the top of the flow that is not close to a real one.

A name that is not there fails: a `prop` the node lacks (`set` too), and `exists: false` when the
path's parent is missing as well, unless an earlier step found the node (a button freed with its menu).
A flow with no `assert`, `wait_until` or `wait_signal` is a warning (`flow-without-check`).

## Writing one

1. Write the flow **before** the UI code, run it, and watch it fail with a clear message (`godot-test-loop`).
2. Assert on state, not pixels. Headless has no renderer and pixel checks are brittle.
3. Prefer `wait_until` over a long `wait`: it is faster and does not break when timings change.
4. Keep each flow to one behaviour. Name the file for it (`pause_menu_resumes.flow.json`).
5. A text assertion compares exact characters. A label with `’`, `…`, `–`, a non-breaking space or `×` fails `equals` against
   the straight, three-dot or ordinary-space version, so write the expected string with the same characters (JSON takes
   `\u2019` and `\u00A0`), or use `contains` on the part that matters (`typography`, `punctuation.md`).
6. When `press` fails, fix the game or reach the button as a player does (open the menu first, scroll its list with `set` on
   `scroll_vertical`). `force` hides the bug the step just found; keep it for a button no mouse is meant to reach.

## Pictures of a state reached by playing

```powershell
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 shot -Json -Quiet -Flow res://test/flows/options_panel.flow.json -Resolution 1920x1080
```

It plays the flow with a display and pictures each `shot` step. Put an `assert` before the step, so that the picture shows what its name says. A
step that fails is `shot-flow-failed`, with a last picture of the screen at that moment, named by the flow's path (`test-flows-options_panel.failed.png`); a flow without a `shot` step gives one at its end (`….end.png`).

## Rotation

Elder Scrolls: Blades tested rotation mid-action, during loading and between a press and its release
(`${CLAUDE_PLUGIN_ROOT}/docs/gdc/folds-accessibility.md`). Each is a flow: `hold` an action, `resize` to the other
orientation, `release`, and assert the game kept the press and laid itself out again.

```json
{ "hold": "jump" },
{ "resize": [720, 1280] },
{ "assert": { "node": "Hud", "prop": "Layout", "equals": "portrait" } },
{ "assert": { "node": "Player", "prop": "IsJumping", "equals": true } },
{ "release": "jump" },
{ "call": "Loading", "method": "Start" },
{ "resize": [1280, 720] },
{ "wait_until": { "node": "Loading", "prop": "visible", "equals": false } },
{ "assert": { "node": "Menu", "prop": "Layout", "equals": "landscape" } }
```

`resize` sets the root window's size, the path an OS resize takes: the stretch mode and aspect apply, the viewport's
`size_changed` fires once and anchored Controls get their new size before the next step. Every flow starts at the
project's window size (`display/window/size/*`), whatever the flow before it did. A flow that ends with an action still
held fails: release it, so a missing release in the game cannot hide behind the runner's clean-up.

A flow fails on its own end line (anything but `ok`, with the step) or on an error of its own printed between its markers. The errors
Godot's C# bindings log (`Handle is not initialized.`, a collected wrapper; godotengine/godot#124587) are `warnings[]` of the run, with the
flow that was running, not failures: rerun, or load every C# resource through one cache. The flows run with a throwaway `user://` folder,
so a setting saved by an earlier run does not reach them.

## Tutorials and notices

Rules from God of War Ragnarok's UI (`${CLAUDE_PLUGIN_ROOT}/docs/gdc/building-the-ui-for-a-aaa-single-player-game.md`):

- Tutorial prompts appear in the same place and style every time, so players learn where to look, and teach one thing each.
  Hold a prompt back a moment and drop it if the player does the action first.
- An in-menu tutorial takes over input: only the action it teaches moves it on, with an arrow to where to look. At most
  seven steps; past that, players mash buttons to get back to the game.
- Once the tutorial is over, no text lectures the player ("Tap a letter below") or spells out what an icon already says
  ("+8 HP +1 ATK" beside the heart and the sword); the icon's meaning is in the Icons table of `docs/STYLE.md`.
- Notices (pickups, quest updates) never share one global queue that shows one at a time: Ragnarok's made players wait.
  Give each screen region its own queue, and hold the others back only for a message that must stand alone (an area name).

Test both with a flow: a wrong action leaves the tutorial on its step and the taught one advances it, and its step count
is at most 7; two notices for different regions are both visible a few frames after they are queued.

```json
{ "action": "ui_cancel" },
{ "assert": { "node": "Tutorial", "prop": "Step", "equals": 1 } },
{ "action": "ui_accept" },
{ "assert": { "node": "Tutorial", "prop": "Step", "equals": 2 } },
{ "assert": { "node": "Tutorial", "prop": "StepCount", "le": 7 } }
```

## Failures

To see the screen when a step fails, play the same flow with `shot -Flow` (above; it needs a display) and look at the `….failed.png`.

`tests-failed` with `runner: flows`; each failure's `name` is the flow file and `message` is `step N (<the step>): <reason>`, for
example `step 2 (...): Hud.text is 3, expected equals 0`. `file` is the flow. Common reasons: `no node <path>` (typo, or built in
`_ready` later - add a `wait`), `no input action <name>` (not in the Input Map), `condition not met after N frames`,
`<button> is hidden (<parent> is not visible)`, `<button> is disabled`, `<button> is scrolled or clipped out of <list>`, `the click at (x, y) did not press <button>: <what took it>`,
`<node> has no property <prop>`, `resize needs [width, height] in pixels, whole numbers from 1 to 16384`, `<action> is not held` (a `release` with no
`hold`), `hold needs an input action name` (`hold: N` alone; frames go on an `action` step), and `the flow ended with
<action> still held`.

## Menus from an add-on

Maaack's Game Template (MIT, GDScript, Godot 4.7) brings main, options, pause and credits menus and a loading screen
(`docs/addons.md`). Its menus are ordinary scenes, so a flow drives them with Input Map actions like any other; write the
flow before trusting its focus order, and check `doctor` for the add-on's licence entry.

## Limits

- C# properties are readable (`prop: "Score"`); private ones are not. Expose what a flow needs as a public property or a method to `call`.
- Of keyboard and mouse, only the click of a `press` is simulated; everything else goes through Input Map actions. Define actions for what you want to drive.
- Flows run the scene alone, not the whole game from the main menu, unless you pass that scene.
- All flows of a run share one process. After each one the runner unpauses the tree, sets `Engine.time_scale` back to 1 and frees nodes the game added to the root window (a toast, a popup layer), and logs a note of what it found. An autoload keeps its own state between flows unless it resets itself: give it a method `hyperdot_reset_flow_state()` (a C# autoload writes `HyperdotResetFlowState()`: Godot calls a C# method by the name it is written with) that puts its state back to what a new game starts with (a run's relics, a saved entry) and the runner calls it on every autoload that has one, before the first flow and after each, so a flow's result does not depend on the order. It may return a String saying what it found dirty, which goes into the note. Without the method, put the state back in the flow that changed it (a `set` or `call` step), or the next flow starts from it.
- Headless, `DisplayServer.WindowGetSize()` stays (0, 0) after a `resize`: read the size from the viewport
  (`GetViewport().GetVisibleRect()`, `Root.SizeChanged`), which a phone's rotation changes too.
- Keep `*.flow.json` out of release builds: `doctor` checks the folder is in each export preset's `exclude_filter`.
