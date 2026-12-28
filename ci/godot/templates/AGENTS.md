# AGENTS.md

Godot 4.8.0 game. Tests, builds and checks go through Hyperdot (`{{SUITE}}`, PowerShell 7). Add `-Json -Quiet` and read `ok` and `error.code`;
`-Quiet` keeps Godot's output in the log file the JSON's `log` field names.

{{KIT_LOCATION}}

Start each session with `/game`: where the game stands and what to do next. `/kit` lists the kit's commands and skills.

```sh
pwsh {{SUITE}} test -Json -Quiet      # build + every test runner; failures carry file, line, message
pwsh {{SUITE}} doctor -Json           # misconfiguration, each with a fix
pwsh {{SUITE}} help                   # every command, flag and skill
```

## Rules

- Test by what the change is (`godot-test-loop`, "What to test"). Behaviour: test first, then the whole suite (before the
  vertical slice, the phase `/game` reports, only pure logic and fixed rules). Tuning: exported values, no test copies them.
  Levels, props, looks: no new test. A fixed bug always gets its regression test. Never skip, delete or loosen a test to get green.
- Done means a fresh `test -Json -Quiet` with `ok: true`; when only `.tscn`/`.tres` files changed, `-Runners content`, unless
  the Stop hook asks for the full run (`verify-before-done`). The plugin's Stop hook runs it when you end your turn: until it has, say so, not "done".
- Engine-free logic lives in plain classes, testable without Godot. Test code and packages stay out of release builds; run `doctor` after touching csproj, `project.godot` or export presets.
- Screenshots, benchmarks and export launches go to the `godot-verifier` subagent, which returns a short verdict. Never
  present a picture or option that the kit's checks or the verifier failed: fix, drop or report the failure.
- A change that adds a system, an autoload or a dependency between scenes goes to the `godot-architect` subagent first; its
  decision in `docs/decisions/` is accepted before code is written.
- `docs/GDD.md` is the scope. Before building anything it does not contain, ask: add it as a feature, or drop it. Tag each test that proves a feature with `GDD:F<n>`.
- The owner alone changes the GDD's pillars, rejected ideas and `won't` features, and accepts or changes a decision. Need one
  changed? Ask, do not edit; a new autoload is named in the `Autoloads:` line of an accepted decision. The Stop hook shows each change.
- Move a task to `doing` before its first edit. In `verify`, give the `godot-design-reviewer` subagent its id and nothing else; the owner decides on a BROKEN.
- Game-specific lessons are in `docs/lessons.md`; read it before changing a system it mentions.
- Push a branch once, when the work is done and the run above has passed; put a status or plan update in the same push.
- A commit a player would notice gets a `Marketing: <the change, in a player's words>` trailer (and `Marketing-Visual: yes` when it is worth a clip); the weekly brief reads only those.
- When the kit gets in the way (a wrong flag, a confusing error, a missing check), append one line to `docs/kit-notes.md`.
- End each reply with `Certainty: NN%` and a clause saying what it rests on: what was run or read, and what was not checked.
