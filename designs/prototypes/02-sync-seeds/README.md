# Prototype for design 02, part E

| File | What it is |
|---|---|
| `Replay.patch` | `RollbackTest` and `Reduce` in `Example.Core/Determinism/Replay.cs`, and their tests in `RollbackTests.cs` (which becomes `partial`, with virtual `Save`, `Load` and `Step` in its small game) |
| `PlantedDesyncs.cs` | the faults and the four fault-free simulations behind the design's table, with the exact counts (two of the faults are in `RollbackTests.cs`). Evidence, not part of the change |

Needs the .NET 10 SDK and no package beyond the example's. Tried on Linux only. In a copy of the kit at `964115a`:

```powershell
git -C <kit> apply <this folder>/Replay.patch
Copy-Item PlantedDesyncs.cs <kit>/examples/csharp/tests/Example.Core.Tests/
dotnet test <kit>/examples/csharp/tests/Example.Core.Tests --filter "FullyQualifiedName~RollbackTests" --logger "console;verbosity=detailed"
```

The clock and `Random.Shared` give other counts in every run, so they are printed and not checked.

Not in it: the text in the `determinism` skill and `docs/`.
