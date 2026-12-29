# Design: catch broken scene merges, and offer a scene-aware merge

When two branches change the same scene, the merge can leave a file that loads without an error and is still wrong: a node
whose parent is gone, or a change to a node that no longer exists. Today `test` passes such a scene. With this change
`validate` fails it and names the file and line. A game that runs several agents at once can also turn on
[gdmerge](https://github.com/hyprtuna/gdmerge) with one switch: it merges by node the scenes that git cannot merge.

## Decision

| Part | Decision | Default |
|---|---|---|
| A. `validate` fails a scene with a lost parent, a dropped change, two nodes at one path or a dropped signal connection | Adopt | On, a failure, no switch |
| B. A git merge driver for `.tscn` and `.tres`: git first, gdmerge (MIT, 0.3.6, one program) for what git cannot merge | Adopt as optional | Off. `init -SceneMerge` turns it on; the kit never downloads gdmerge |
| A check of every merged file | Adopt, inside the driver | On whenever B is on |
| Godotwright as the merge tool | Do not adopt | - |
| Merging `project.godot` | Not part of this design (question 3) | git's text merge, as today |

Part A stands alone and should ship first. It finds these four faults whatever made them: git, gdmerge or a hand edit. **It does
not find** an exported node path to a node that is gone (7 of 971 public scenes already have one), or a merge that is whole but
wrong.

## Today

- `ci/godot/tools/validate.gd:60-73` instantiates every scene and fails it only when nothing comes back or a saved key is lost.
- Godot 4.8 only **warns** about a lost node (`scene/resources/packed_scene.cpp`). It moves a node with no parent to the scene's
  root and drops a change to a missing node. The next save in the editor makes the loss permanent.
- `ci/godot/tools/validate_logger.gd:5` reads "warnings (1) are not failures", so nobody sees that warning.
- The edit hook does not help: it loads a scene and does not instantiate it (`ci/godot/tools/editcheck.gd:1`).
- `.agents/skills/requests/SKILL.md:61-64` sends parallel items to separate worktrees and says "merge the branches one at a time
  and run the tests after each". The tests it relies on are the ones that miss this.
- The kit has no merge driver. Its own `.gitattributes` holds only `*.ps1 text eol=lf`.

## Design A: `validate`

### Files

| File | Change |
|---|---|
| `ci/godot/tools/validate_logger.gd` | Also keep warnings that contain "has vanished"; new `vanished()`; `take()` clears them |
| `ci/godot/tools/validate.gd` | `_check` takes the logger; new `_misplaced_nodes`, `_clashing_nodes`, `_dropped_connections` and three small helpers |
| `ci/godot/lib/Common.ps1:1430` `Get-FailureLocation` | Skip the kit's own `ci/godot/tools/` lines in a backtrace. Without this the JSON names `validate.gd` as the failing file |
| `tests/orphan-fixture/`, `tests/Test-OrphanNodes.ps1` | New (see Tests) |

The prototype adds about 105 lines to the first three files.

### Functions

```gdscript
# validate_logger.gd: Godot's warnings since the last take() about nodes whose place in the scene is gone
func vanished() -> PackedStringArray

# validate.gd
func _check(path: String, capture: Object) -> String
func _misplaced_nodes(path: String, scene: PackedScene, warnings: PackedStringArray) -> PackedStringArray
func _clashing_nodes(path: String, scene: PackedScene) -> PackedStringArray
func _dropped_connections(path: String, scene: PackedScene, top: Node) -> PackedStringArray
```

### Control flow

1. The scene is instantiated as today. The logger keeps the warnings.
2. The scene's saved state is searched for two nodes at one path, and for a connection from or to a node that is not there. A
   connection that Godot restored by unique id is fine.
3. Each warning is compared with the nodes **this** scene saves (its `SceneState`):

```gdscript
var state := scene.get_state()
for i in range(1, state.get_node_count()):
	var name := state.get_node_name(i)
	var parent := str(state.get_node_path(i, true))
	var moved := "Parent path '%s' for node '%s' has vanished" % [parent, name]
	# and: "Node '%s/%s' was modified from inside an instance" for a dropped change
```

4. A match is a failure. No match means that the fault is in a scene this one instances; that scene is checked on its own.

Two simpler ways are wrong. **Failing on any such warning** would also fail every scene that instances the broken one. **Comparing
parent paths in the text** fails good scenes: a parent can be inside an instanced or inherited scene, and Godot 4.8 can find a
moved node again by its unique id.

### Output

An ordinary `validate` failure with `file` and `line`; no new error code or JSON field:

```text
node N is saved under P, which is not in the scene or stands later in the file (res://bad_merge.tscn:5): Godot puts it under the root
the scene changes Part/Leg, which its instanced or inherited scene no longer has (res://bad_instance_override.tscn:9): the change is dropped
```

## Design B: the merge driver

### Files

| File | Change |
|---|---|
| `ci/godot/hyperdot.ps1:280` | New switch `-SceneMerge` for `init`, beside `-Promo`; called at `:1062` |
| `ci/godot/lib/Common.ps1:1524` | `'SceneMerge'` in the `init` row of `$KitCommandFlags`. Without it the switch is refused with `invalid-arguments` |
| `ci/godot/lib/Init.ps1` | New `Add-SceneMergeDriver($Info)` |
| `ci/godot/templates/scene-merge.sh` | New: the driver |
| `ci/godot/lib/Doctor.ps1` | New `Get-SceneMergeState`, called after the git remote checks in `Invoke-Doctor` (`:1031`) |
| `.agents/skills/requests/SKILL.md:64` | What to do after a merge (below) |
| `docs/usage.md:62` (worktrees), `docs/help.md:72`, `docs/reference.md:64`, `docs/json.md:66` | The switch, the error code |

### Command line

```bash
hyperdot.ps1 init -SceneMerge
```

`Add-SceneMergeDriver` does this, and is safe to run again:

1. No `gdmerge` on PATH (`Get-Command gdmerge -CommandType Application`, as `Assert-Ffmpeg` does in `ci/godot/lib/Audio.ps1:49`):
   stop with **`gdmerge-not-found`** and say where to get it (the release page, or `cargo install gdmerge`).
2. Not a git repository (`Get-GitRoot`, `Common.ps1:1343`): `Write-InitStep skipped`.
3. Add `*.tscn merge=gdmerge` and `*.tres merge=gdmerge` to the root `.gitattributes`, where `git check-attr merge` answers
   `unspecified`. A rule for another tool stays. This file is committed and shared.
4. Copy the driver into the clone's `.git` folder and set `merge.gdmerge.name`, `.recursive` (`binary`) and `.driver` with
   `git config --local`. This is **not** shared.

The driver, `scene-merge.sh`, does this for each file:

1. No gdmerge on PATH: git's text merge, as today.
2. git's text merge. If it is clean and the file is whole, that is the result.
3. Otherwise gdmerge merges the three original files. If it asks, or the result is not whole, git reports a conflict.

**"Whole" is two checks:** `gdmerge check`, and that every node stands after its parent. The second is ours. gdmerge 0.3.6 can
write a child above its parent; Godot 4.8 then moves the child to the root, and `gdmerge check` says "ok".

**Why git goes first.** A merge that works today then stays exactly as it is. With gdmerge first, 23 of 1,122 merges that git does
well became conflicts (below). The price: git's own silent mistakes stay too.

**Why the check is inside.** A rule in a skill can be forgotten; this cannot. It also covers rebase and cherry-pick.

**Why not `gdmerge git-install`.** It sets up gdmerge alone, without a check. If someone runs it later it replaces our driver
(tested), and `doctor` says so.

**Once per clone.** Linked worktrees share the `.git` folder, so one `init -SceneMerge` covers every agent worktree. A new clone
has the `.gitattributes` lines but no driver, and git then uses its text merge. The switch must be run again there.

### `doctor`

`Get-SceneMergeState([string]$ProjectDir)` returns `{ Rule; Driver; Program; Worktrees }`, through `Invoke-GitBounded`.

| State | Check |
|---|---|
| No rule, one working copy | Nothing. Most games never need this |
| No rule, two or more worktrees | INFO "Agents in several worktrees can change the same scene; gdmerge merges scenes by node", fix `init -SceneMerge` |
| Rule, but no driver in this clone, another one, or an older copy of the script | WARN, fix `init -SceneMerge` |
| Rule and driver, but no program | WARN "git merges scenes as text here", fix: install it |
| All present | OK with the version |

### What the `requests` skill tells agents

> After each merge, run `test`: `validate` fails a scene that lost a node's place, a change or a connection. It cannot see a merge
> that is whole but wrong, so read the scene's diff too. If git reports a conflict in a scene that has no conflict markers, run
> `gdmerge check <file>` for the reason, then repair the scene by hand or take one side and redo the other side's change. Never
> `git add` it as it is. Give two agents the same scene only when you must.

## Failure cases

| Case | What happens |
|---|---|
| gdmerge missing during a merge | The driver runs git's text merge: a conflict or git's own result. Tested |
| gdmerge crashes or cannot read a file | The driver always ends with 0 or 1, so git reports a conflict. Tested with a killed program; without this git stops with "failed to execute internal merge" and leaves no conflict to solve |
| gdmerge is slow | Under 4 s for 20,000 nodes. A made-up scene of 260,000 nodes took almost seven minutes. git has no time limit for a driver |
| Windows | Git for Windows runs drivers in its own `sh`, so the script should work; `init` writes it with `\n` line ends. **Not tested** |
| Merge button on GitHub | Runs no local driver, so it is git's text merge. Part A finds the damage in CI |
| The merge is right, but `check` fails | `gdmerge check` also reports a node path that was wrong before the merge. Git then shows a conflict in a good file. If the old version gives the same errors, `git add` it |
| The merge is whole and wrong | 2.7% of the random merges below, 4.2% without unique ids. The tests and a look at the diff are the only guard |
| An older game fails `validate` after the update | The scene really has lost data. Open it, fix or remove the node, save. Two of 432 public scenes do |
| Godot rewords its warning | `validate` would go quiet again. The self-test fails on that Godot version |
| Godot 4.4 | No `Logger`, so part A does nothing there (`validate.gd:17`) |

There is no switch to silence part A. A lost export already fails without one (`validate.gd:97-100`), and it is the same loss.

## Tests

- `tests/orphan-fixture/`: nine broken scenes and nine good files. Broken: a plain orphan, a deeper one, one under an instanced
  child, one in an inherited scene, a dropped change in an instance and in an inherited scene, a node above its parent, two nodes
  at one path, and a connection from a missing node. Good: editable children, an inherited scene, scenes that instance a broken
  one, a node made in `_init`, and a node with a connection that Godot finds again by unique id.
- `tests/Test-OrphanNodes.ps1` (written): exactly the nine fail, each with its line and message. Step in `self-test.yml` beside
  `:959`, part `screens`.
- `tests/Test-SceneMerge.ps1` (written, about 10 s): a throwaway repository and a **fake** `gdmerge` on PATH, so the test downloads
  nothing. It covers: both files written, a second run changes nothing, git's clean merge stays, a failed check, a child above
  its parent and a crash become conflicts, a missing program falls back. Still to add: a clone gets the WARN from `doctor`.
- Rows in `docs/self-tests.md` (beside `:40`) for both. Run `tests/Get-CoverageMap.ps1`. `gdmerge-not-found` goes in
  `docs/json.md` and is raised in `tests/Test-SceneMerge.ps1`.
- `.github/scripts/job-patterns.json`: `validate` is already in the `measure` pattern; add `validate_logger` and `tests/orphan-fixture/`.
- Changelog fragments: `Changed:` for part A, because a passing game can start to fail, and `Added:` for part B.

## Proved so far

**Part A**, prototype in a copy of the kit, Linux, Godot 4.8 (patches, fixture and scripts are in `prototypes/04-scene-merges/`):

| Run | Result |
|---|---|
| The broken merge, before the change | Passed |
| `Test-OrphanNodes.ps1` | 9 fail, 9 pass, with the right lines |
| `examples/gdscript`, `examples/csharp/game` | All pass |
| `Test-StaleTres`, `Test-StrictWarnings`, `Test-FailureProblems`, `Test-LibNames` | Pass |
| 432 scenes from public repositories | 2 fail, both true: Road Generator `test/integration/agent test.tscn` and Asset Placer `demo/demo2.tscn` change nodes that are gone |

**Part B**, Linux, gdmerge 0.3.6. `Test-SceneMerge` and `Test-CommandFlags` pass. With the real gdmerge in a small repository, a
merge and a rebase that lost a parent became conflicts, a merge git could not do came out right, and a worktree had the driver.

*Real scenes.* Only one real merge in six public repositories changed the same scene on both sides. So merges were built from 2,375
pairs of successive commits to one scene in three of them:

- In 1,126 pairs git can take the earlier change out of the later version, which gives two branches with a known answer; 1,122 were
  usable. This choice favours git: it keeps only what git can combine. git gave the later commit's scene in 1,068 and gdmerge in
  1,047 (7 of them in another node order). In 52, both gave the same other result. The rest of gdmerge's: 18 conflicts and 5 files
  with a child above its parent. Our driver gave what git gives.
- In 1,249 git cannot, 10 of them with a scene that was already broken. Of the other 1,239 our driver merged 618 and left 621 as
  conflicts. **Nobody knows the right answer for these**: 618 is the number of files that are whole, not of files that are right.

*Random edits.* The same 6,000 merges for each tool: scenes of 8 `Node2D`, 1 to 3 adds, deletes, renames, moves or changed
values a side. In 1,558 both sides changed the same thing, so a tool should ask. This is far harsher than normal work.

| Tool | Right | Conflict | Broken file | Wrong, no warning |
|---|---|---|---|---|
| git, with or without unique ids | 38.7% | 55.8% | 3.0% | 2.5% |
| gdmerge alone, with ids | 61.7% | 25.5% | 12.5% | 0.2% |
| gdmerge alone, without ids | 58.5% | 25.8% | 13.9% | 1.8% |
| **Our driver, with ids** | 61.7% | 35.6% | 0 | 2.7% |
| **Our driver, without ids** | 59.4% | 36.4% | 0 | 4.2% |

"Broken" is judged by our script as Godot reads the file. `gdmerge check` passed 333 of gdmerge's 751 broken files with ids. When the
two sides' edits did not touch each other, gdmerge was right in 2,100 of 2,100 and git in 813; git's others were conflicts.

So plain git also leaves broken and wrong files, which is why part A comes first. Do not oversell part B: here it leaves 36% fewer
conflicts than git and no broken files, but not fewer wrong ones. It pays off when many agents work at once.

**Why not Godotwright** (0.18.1). In 60 of these merges with ids it had 21 right, 34 conflicts and 5 wrong without a word: 3 brought a
deleted node back, 2 doubled a node. On a clash it keeps "ours" and puts no marker in the file.

**Not proved.** Windows and macOS; the `doctor` checks, which are only designed; the driver under real agents. The random merges were
judged by a script, not by people.

## Work plan

S is up to a day, M a few days.

| Step | Size | Stop if |
|---|---|---|
| 1. Part A with its fixture, self-test, docs and changelog entry | S | A scene that opens and saves unchanged in the editor fails |
| 2. The `requests` skill: `test` after each merge now finds broken scenes | S | - |
| 3. `init -SceneMerge`, `gdmerge-not-found`, `Test-SceneMerge.ps1`: written, to be run on Windows | S | The driver does not run under Git for Windows |
| 4. The `doctor` checks, the rest of the skill text, `docs/usage.md` | S | The INFO shows up in games that do not use worktrees for agents |

Each step leaves the kit green, and step 1 is useful on its own.

## Open questions for the owner

Decided: a dropped change **fails**, like a lost node. The saved value is lost on the next save, which is why a renamed export
already fails. Both public finds are of this kind, so the changelog must say that some games will start to fail.

1. **Should the kit download gdmerge?** *Recommendation: no.* It is a young project from one publisher, and few games need it.
   Name the release page and leave the choice to the user.
2. **git first, or gdmerge first?** gdmerge first, with both checks, leaves 0.2% silent mistakes in the random merges with ids instead of 2.7%,
   and turns merges that work today into conflicts. *Recommendation: git first*, so that switching it on makes nothing worse.
3. **What about `project.godot`?** Two branches that each add an autoload conflict in git; Godotwright merged that case.
   *Recommendation: leave it to git.* The conflict is loud and easy to fix, and a wrong merge of settings is hard to notice.
   Look again if agents hit it often.
