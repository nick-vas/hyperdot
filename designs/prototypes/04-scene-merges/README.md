# Prototype for design 04: broken scene merges

Made against the kit at commit `964115a`. Run on Linux with Godot 4.8 only.

| File | What it is |
|---|---|
| `validate.patch` | Part A: `validate` fails a scene that lost a node's place, a change or a connection. Has `tests/Test-OrphanNodes.ps1` |
| `orphan-fixture/` | The project for that test: copy it to the kit's `tests/`. Nine scenes named `bad_*` must fail, all else must pass |
| `init-scene-merge.patch` | Part B: `init -SceneMerge`, the driver `ci/godot/templates/scene-merge.sh`, `tests/Test-SceneMerge.ps1` |
| `merge-tests/` | The scripts behind the numbers: `edits.py` (random edits, git and gdmerge on the same merges), `apart.py` (edits that never touch each other), `pairs.py` and `pairs_sum.py` (pairs of successive commits), `canon.py` (compares two scenes) |

The two patches do not need each other.

```bash
git apply validate.patch && cp -r orphan-fixture <kit>/tests/       # in a copy of the kit
GODOT_BIN=<godot 4.8> pwsh tests/Test-OrphanNodes.ps1
git apply init-scene-merge.patch
pwsh tests/Test-SceneMerge.ps1 && pwsh tests/Test-CommandFlags.ps1  # no Godot and no gdmerge needed

export PATH=<folder of gdmerge 0.3.6>:$PATH DRIVER=<kit>/ci/godot/templates/scene-merge.sh
python3 merge-tests/edits.py gdmerge 2000 1                         # and seeds 2 and 3
python3 merge-tests/apart.py gdmerge 1 700                          # and seeds 2 and 3
python3 merge-tests/pairs.py gdmerge <repository> out.jsonl && python3 merge-tests/pairs_sum.py out.jsonl
```

`pairs.py` was run on godot-open-rpg, Pixelorama and godot-demo-projects, with their full history.

**What it does not do:** the `doctor` checks, the documentation, the workflow steps and the skill text of the design. `validate` does
not find an exported node path to a missing node. Nothing was run on Windows or macOS.
