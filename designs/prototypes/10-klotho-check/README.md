# Prototypes for design 10, the kit's checks on Klotho

`Program.cs` runs the kit's `DeterminismCheck` and Klotho's own `SyncTestRunner` on the same simulation, clean and with the two
faults of `Faults.cs`, and prints the table of design 10. Tried on Linux with .NET 10 and Klotho 0.21.0.

It is built inside a clone of [Klotho](https://github.com/xpTURN/Klotho), because it uses the verification systems there:

1. In the clone, copy the determinism verification tool's project under `Tools/` to a new folder beside it, without its `Program.cs`.
2. Put these two files in that folder. Set `net10.0` and `ImplicitUsings`, and compile the kit's
   `examples/csharp/src/Example.Core/Determinism/Replay.cs` with it.
3. `dotnet run -c Release`.

Not in here: Klotho itself, a game, networking, and Klotho's Godot part.
