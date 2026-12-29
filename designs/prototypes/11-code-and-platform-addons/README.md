# Prototypes for design 11

Only our own code; no add-on is copied here. Everything ran on Linux x86_64 with Godot 4.8.0 and .NET 10, except where noted.
Nothing ran on Windows, macOS or a phone.

- `core/`: files for `examples/csharp/src/Example.Core` (`Saves/`, `Phases/`, `Abilities/`) and `AddonJoinTests.cs` for its
  test project. **First apply `../13-newer-saves/kit-fix.patch`**: without it three tests about newer saves fail. Then
  `dotnet test examples/csharp/tests/Example.Core.Tests` (636 pass). `-p:ForgeSource=<path>/Forge.csproj` builds against Forge's main branch and turns its SyncTest on.
- `sg-physics-2d/`: the GDScript SyncTest with an SG simulation (`run.gd` is started with `-s`), and the same in C#
  (`SgSim.cs` needs the kit's `Determinism/Replay.cs`).
- `nebula/` (needs the add-on, and IPv6 support in the system): a small game with a server that moves runners, and `SoakMain.cs`, which joins it to `soak`.
- `gdplanningai/`: a two-step plan and its GUT tests.
- `discord/`: an autoload for rich presence. Only its fallback ran: the library did not load.
- `xbox/`: `IPlatformServices` on Microsoft's C# classes. Compiled, and only its fallback ran.
- `aot/`: LogicBlocks, SaveFileBuilder and Forge's core in one natively compiled program (`dotnet publish -r linux-x64`; set the path
  to `Example.Core.csproj` in `Aot.csproj`).
