# Never overwrite a save from a newer version of the game

A player updates the game on one device and plays on. Another device, still on the old version, gets that save through a cloud. The old version cannot read it. Hyperdot promises that such a save is "neither loaded nor overwritten" (`.agents/skills/saves/SKILL.md:74`). Loading keeps that promise. Saving breaks it. This change makes saving refuse too, so the player does not lose the newer progress.

This design covers a fault in Hyperdot itself, found while testing SaveFileBuilder ([11](11-code-and-platform-addons.md)). It needs no add-on.

## Today

`SaveStore.Load` (`examples/csharp/src/Example.Core/Saves/SaveStore.cs:146`) returns `TooNew` and touches nothing. `SaveStore.Save` (`:70`) never looks at what is on disk:

| Step | The newer save |
|---|---|
| First `Save` by the old version, whether or not it called `Load` | moved to `.bak` |
| Second `Save` | **gone** |

`SaveResolved` (`:112`) has the same gap for the cloud. If the other device's save is newer and the player picks "Keep this device", the next upload replaces it.

The existing test `ASaveFromANewerGameIsNeitherLoadedNorTouched` calls only `Load`.

## Design

| File | Change |
|---|---|
| `examples/csharp/src/Example.Core/Saves/SaveStore.cs` | `Save` and `SaveResolved` throw `InvalidOperationException` before they change anything |
| `examples/csharp/tests/Example.Core.Tests/SaveStoreTests.cs` | two new tests, five cases |
| `.agents/skills/saves/SKILL.md:74`, `:129` | say that saving refuses, and that a test must save twice |
| `changelog.d/save-newer-version.md` | `Fixed:` with the advice to copy the file again |

- `Save` reads the save, `.tmp` and `.bak`. If any of them is valid and from a newer version, it throws. `Load` uses the same rule, so the two always agree.
- `SaveResolved` also checks the version of the other device's save, before it takes over any of its history.
- The message names the file and both versions.

**Why throw, and not return a status?** `Save` returns the new `SaveMeta`, and callers use it. A quiet "not saved" is easy to miss, and then the player loses this session's progress without a word.

**Not done:** a way to force the save. A game that wants one can move the newer file aside first, where the player can still get it back.

## Failure cases

| Case | What happens |
|---|---|
| The game ignored `TooNew` and saves on a timer | It gets the exception each time. It should have shown "please update the game" after `Load` |
| The newer file is damaged | It fails its checksum, so its version is not trusted. `Save` works as today |
| A cloud client brings the newer file while the game runs | The next `Save` throws. Without this check it would be lost |
| Speed | Three small files are read for each save. A save already waits for the disk, so no difference is expected. Not measured |

Games already copied from Hyperdot keep the old file. Only the changelog tells them.

## Proved so far

On Linux with .NET 10, in a copy of the kit at `964115a`:

- Without the fix, the four cases of the first test fail. With it, all 620 tests of `Example.Core.Tests` pass.
- `Test-Skills.ps1` and `Update-Changelog.ps1 -Check` pass.

Not proved: Windows, macOS, and a real cloud service.

## Work plan

1. **S** (under a day) Apply [`kit-fix.patch`](prototypes/13-newer-saves/kit-fix.patch). It holds the code, the tests, the skill text and the changelog line. Then run `tests/Get-CoverageMap.ps1`.

This is worth doing before the other designs, because it can cost a player their save.
