# Determinism: sources and measurements

The research behind the `determinism` skill and the C# example's `Determinism/Replay.cs` (`IDeterministic`,
`DeterminismCheck`, `DeterministicRandom`), gathered on 2026-10-21. It draws on the .NET runtime source and issues,
Microsoft and Godot documentation, Box2D, Jolt, GGPO and Factorio. Tests ran on Linux x86_64 (Intel Xeon 2.8 GHz with
FMA, AVX2 and AVX-512F, 4 cores), .NET SDK 8.0.131 (runtime 8.0.31), Godot 4.7.2 mono and standard, and Godot 4.6.1
standard for one comparison. Marks: **tested** means run here, **source** means read in the code, **doc** means stated
by the vendor or author, and **unconfirmed** means not verified.

## Sources

| Source | What it gave |
|---|---|
| [dotnet/runtime #64591](https://github.com/dotnet/runtime/issues/64591), [#64604](https://github.com/dotnet/runtime/issues/64604) | The JIT keeps `fmul` and `fadd` on Arm64: contraction is "not an IEEE 754 compliant optimization"; the runtime's native code builds with `-ffp-contract=off` |
| Red Hat [.NET known issues](https://docs.redhat.com/en/documentation/net/3.0/html/release_notes_for_rpms/known_issues) (search summary) | Different `Math.Cos` values on different platforms are "expected behavior" |
| [System.Random](https://learn.microsoft.com/en-us/dotnet/fundamentals/runtime-libraries/system-random), [Random.cs](https://raw.githubusercontent.com/dotnet/runtime/main/src/libraries/System.Private.CoreLib/src/System/Random.cs) | No promise across major versions; seeded instances use the legacy generator |
| Erin Catto, [Determinism](https://box2d.org/posts/2024/08/determinism/) (Box2D, 2024) | Fixed-point is no longer required; FMA and trigonometry are the traps; test it in CI |
| Glenn Fiedler, [Floating Point Determinism](https://gafferongames.com/post/floating_point_determinism/) | Same compiler and architecture make floats repeatable |
| Jolt, [Architecture: Deterministic Simulation](https://raw.githubusercontent.com/jrouwe/JoltPhysics/master/Docs/Architecture.md) | The conditions, and `CROSS_PLATFORM_DETERMINISTIC` |
| [Godot: using Jolt Physics](https://docs.godotengine.org/en/latest/tutorials/physics/using_jolt_physics.html); Godot 4.7 `modules/jolt_physics/SCsub`, `platform/*/detect.py` | Jolt is the default for new projects; built without the cross-platform option; C++ built with `-ffp-contract=off` or `/fp:strict` |
| GGPO [Developer Guide](https://github.com/pond3r/ggpo/blob/master/doc/DeveloperGuide.md) | SyncTest |
| Jonathan Blow, [The Implementation of Rewind in Braid](https://www.youtube.com/watch?v=8dinUbg2h70) (GDC; [notes](gdc/rewind-in-braid.md)) | Record full state every frame; keyframes diffed against a default entity, frames against their keyframe; chunked forgetting: `Determinism/Rewind.cs` |
| Factorio [FFF #55](https://factorio.com/blog/post/fff-55), [FFF #47](https://factorio.com/blog/post/fff-47), [forum](https://forums.factorio.com/viewtopic.php?p=380267) | A checksum every tick; diff the first diverging tick; `sin` differs between Windows and Linux |
| Bettner and Terrano, [1500 Archers on a 28.8](https://www.gamedeveloper.com/programming/1500-archers-on-a-28-8-network-programming-in-age-of-empires-and-beyond) (GDC 2001) | Out-of-sync errors were the hardest problem in lockstep |
| [Backdash](https://github.com/Delta3-Studio/BackdashGodotSample) (MIT), [godot-rapier-physics](https://github.com/appsinacup/godot-rapier-physics) | A GGPO-style C# library with a SyncTest session; a physics add-on with an optional cross-platform build |
| "Automated Testing and Instant Replays in Retro City Rampage" (GDC, about 2015; [notes](gdc/retro-city-rampage-replays.md)) | Always-on input recording dumped on exit or assert, skip to the bug's frame, per-button run-length streams under zlib (1 to 8 KB), one-byte checksums, separate random streams, no engine callbacks in gameplay, a header version that switches old behaviour on: `Determinism/InputLog.cs` |

## .NET floating point (tested)

A 64-body `float` simulation (square roots, `MathF.Sin` and `Cos`, drag) for 20,000 steps, a `double` orbit with
`Math.Sin`, `Atan2`, `Pow`, `Exp` and `Tan`, a FixedMath.NET simulation and an integer Q16.16 one, each hashed by the
bits of its final state:

| Configuration | Result |
|---|---|
| Debug, Release | Identical hashes for all four |
| `DOTNET_TieredCompilation=0`; `DOTNET_TieredPGO=0`; `DOTNET_TC_QuickJit=0` | Identical |
| `DOTNET_EnableFMA=0`, `EnableAVX2=0`, `EnableAVX512F=0`, `EnableHWIntrinsic=0` | Identical |
| `Vector<float>` sum of 10,007 values, AVX2 (8 lanes) and `DOTNET_EnableAVX2=0` (4 lanes) | `0x44E31562` and `0x44E31568`: different |
| The same sum as a plain loop | Different again (1816.6674 against 1816.6682) |
| `a*b+c` with 0.1f, 10f and -1f, against `MathF.FusedMultiplyAdd` | 0 and 1.4901161E-08: the JIT does not fuse (also in `double`) |

- `Math.Sin`, `Cos`, `Pow`, `Exp` and `Atan2` call the platform C library, so they can differ in the last bit between
  operating systems: Factorio saw `sin` give 0.0071067363577805 on Windows and 0.0071067363577804 on Linux. `Sqrt` and
  `+ - * /` are correctly rounded everywhere (Box2D: "sqrtf is deterministic").
- Box2D: "Conventional wisdom is that cross-platform determinism requires fixed-point math. This used to be true in the
  32-bit era"; "FMA must be disabled for cross-platform determinism"; "atan2f gives different answers on different
  platforms"; "Determinism is a brittle feature ... it needs to be tested using continuous integration".
- Fiedler: deterministic results are possible "provided you use an executable built with the same compiler, run on
  machines with the same architecture". .NET's JIT generates code per machine, so "the same binary" means less in C#.
- Arm64 was not tested here; the JIT's behaviour there comes from #64591.

## Banned calls as build errors (`init -Simulation`, tested 2026-12-29)

`init -Simulation <folder>` adds [Microsoft.CodeAnalysis.BannedApiAnalyzers](https://www.nuget.org/packages/Microsoft.CodeAnalysis.BannedApiAnalyzers/5.6.0)
to the project that builds the folder, with `BannedSymbols.txt` (clocks, global generators, per-process hashes, threads, the
C library's mathematics, and in a Godot project the engine's own of these). A `.globalconfig` turns its rule RS0030 off for the project and an `.editorconfig` in the
folder makes it an error there, so the rest of the game may read the clock. `ci/godot/tools/New-BannedSymbols.ps1` writes the list from
a `GodotSharp.dll`; run it again for a new Godot.

Measured on 71 lines, 68 that break determinism and 3 harmless ones (`tests/simulation-fixture`): 52 of the 68 do not build. The 16 others:
helpers in another project (3), the order of a hash table (5), text in the machine's culture, a call through `dynamic`, two through generic
code, a native import, and three silenced by a pragma or `[SuppressMessage]`. One harmless line, a `nameof`, is reported too. Every call to a `GetHashCode` is refused, an `int`'s harmless one too: the list cannot tell them apart, and a checksum of your own is
better anyway. A project that already uses the analyzer keeps its own list, and `init` says so: add the rows you want to it.
It is a net under the replay tests, not a replacement: only a replay proves that a simulation repeats.

## Other sources of nondeterminism in .NET (tested)

| What | Result |
|---|---|
| `new Random(42)` in two processes | The same sequence (`1434747710 302596119 269548474 ...`) on runtime 8.0.31 |
| `HashCode.Combine(42, 1, 2, 3)` in two processes | 1215531979, then -295045105; `string.GetHashCode()` and tuples also change; `42.GetHashCode()` does not |
| `Dictionary` after removes and adds | New keys fill freed slots: order follows the add and remove history, not insertion |
| `float.Parse("0.5")` with `LANG=de_DE.UTF-8`; with `fr_FR` | 5; `FormatException` (also inside Godot C#) |

Microsoft: "you shouldn't assume that the same seed will result in the same pseudo-random sequence in different versions
of .NET". The source keeps the legacy generator for seeded instances "to respect the same algorithm that's been used in
the past". `System.Random` exposes no state to save or restore, which rules it out for rollback; Godot's
`RandomNumberGenerator` (PCG32) has a saveable `State`. `Parallel.For` and `ConcurrentDictionary` order were not tested.

## Godot physics (tested)

200 `RigidBody3D` (boxes and spheres) dropped on a floor for 300 physics frames, headless, hashed with SHA-256 over all
transforms; 300 `RigidBody2D` for 2D.

| Run | GodotPhysics3D | Jolt | GodotPhysics2D |
|---|---|---|---|
| Three separate runs | Identical | Identical | Identical |
| Pinned to one core; mono instead of standard; Godot 4.6.1 instead of 4.7.2; separate physics thread | Identical | Identical | Not run |
| The same bodies added in reverse order | Different | Different | Not run |
| One unrelated body added far away at frame 5 | Different | Identical | Not run |

- Jolt's conditions: "The APIs that modify the simulation are called in exactly the same order" and "The same binary code
  is used"; cross-platform needs `CROSS_PLATFORM_DETERMINISTIC` ("approximately 8% slower"), which Godot's 4.7 build
  does not define. Jolt's contact callbacks and active-body order are nondeterministic.
- Godot compiles its C++ with `-ffp-contract=off` (or `/fp:strict` on MSVC), but uses the platform math library and
  separate SSE and NEON paths; no document promises GodotPhysics across machines.
- Rapier for Godot: "locally deterministic, optionally cross platform deterministic", the latter as a slower build (not
  tested).

## Fixed-point and integers (tested, Release, x64)

| Work | float | FixedMath.NET `Fix64` | FixedMathSharp `Fixed64` | Integer Q16.16 |
|---|---|---|---|---|
| 1.28 M body-steps (sqrt, 1/x, sin, cos, multiply-adds) | 19 to 20 ms | 1.19 to 1.41 s (60 to 74 times) | Not run | 12 to 17 ms |
| 50 M multiply-adds | 135 to 144 ms | 374 to 494 ms (2.8 to 3.6 times) | 624 to 800 ms (4.6 to 5.6 times) | Not run |
| 5 M `Sin` | 17 to 33 ms | 958 to 990 ms | 748 to 914 ms | Not run |
| 5 M `Sqrt` | 14 ms | 863 to 924 ms | 824 to 968 ms | Not run |

- FixedMath.NET: NuGet 1.0.1 (2021), Q31.32, Apache-2.0, unmaintained. FixedMathSharp: NuGet 7.1.0, net8.0, Q32.32, MIT,
  vectors and quaternions. Both licences read from the package files.
- `(long)Math.Sqrt((double)x)` is the correctly rounded IEEE square root, so it is exact on every platform for x below
  2^52.

## Replays and desync detection (doc)

- GGPO's SyncTest is "a special, single player session which is designed to find errors in your simulation's
  determinism": it runs "a 1 frame rollback for every frame" and "raises an error if they differ". Its guidance: keep the
  random state in the game state, no wall-clock time, beware statics.
- Factorio checks a "Heuristic CRC ... taken every tick"; on a desync the replay finds the first bad tick and the saves
  are diffed, usually "just a value of one variable".
- Backdash has `SyncTestSession` (read in the DLL); its 0.8.0 preview targets net10.0 only, 0.3.x targeted net8.0.

## Engine completion signals (tested)

A probe scene on Godot 4.7.2 standard, headless, started a one-second silent `AudioStreamWAV`, a one-second
`AnimationPlayer` animation, a one-second `Tween` and a one-second `SceneTreeTimer`, and logged the physics tick of each
signal, 20 runs per mode. Real time: `finished` on ticks 56 to 62, `animation_finished` on 60 or 61, the tween and the
timer always on 60. With `--fixed-fps 60`: the sound had not finished after 200,000 ticks (audio follows the wall clock:
after 100,000 ticks, 0.47 s after the engine started, 0.28 s of the sound had played), the animation always 61, tween and timer
60. Hence the skill's rule: gameplay counts its own ticks.

## The C# example's toolkit

`examples/csharp/src/Example.Core/Determinism/Replay.cs` turns the above into code: `IDeterministic` (`Save`, `Load`,
`Step`, `Checksum`), `DeterminismCheck.Record` (a checksum every `interval` ticks), `Verify` (the first checkpoint that
differs), `SyncTest` (every tick, re-run the last `depth` ticks and compare; depth 7 in `RollbackTests`; with `describe`, `Divergence.Fields` names each field that differs and both values), `RollbackTest` (steps wrong
inputs, loads, steps the real ones and compares with a simulation that never guessed: it finds a table by tick that `Load` does not clear, which
`SyncTest` cannot see), `Reduce` (cuts a failing run to a short one that still fails), `Fnv1a` (a hash that is the same in every process)
and `DeterministicRandom` (xorshift64*, its whole state one `ulong`). `DeterminismTests.cs` runs a ball in 1/1000 px
integer units for 3600 ticks: the replay matches all 61 checkpoints, an input changed at tick 137 is found at tick 180,
SyncTest catches a shared `System.Random` kept outside the state, `TheRandomSequenceIsFixedForever` pins the generator's
first values, and `TheChecksumIgnoresTheProcess` checks FNV-1a against its published vector for "a". `InputLog.cs` stores a session's input
for playback (numbers in [gdc/retro-city-rampage-replays.md](gdc/retro-city-rampage-replays.md)).

For GDScript, `ci/godot/templates/determinism/sync_test.gd` is the same test: `SyncTest.run(sim, inputs, depth)` answers ""
or the tick, the path of the field and both values. On `tests/sync-test-fixture` (3,600 ticks, Godot 4.8.0) it took about 80 ms
at depth 1 and 200 ms at depth 7; a value refreshed every 8 ticks outside `save()` passes at depth 1 and is named at depth 7.

## Klotho, an option for new C# games

[Klotho](https://github.com/xpTURN/Klotho) 0.21.0 (Apache-2.0) is a whole framework: its own fixed-point numbers, entities,
physics, navigation, networking, reconnect, spectators and replays. The kit's templates are small parts for a simulation you wrote.

| | The kit's `RollbackSession` | Klotho |
|---|---|---|
| Your simulation | Any C# class with four methods | Klotho's components and systems, `FP64` numbers |
| Physics, navigation | Yours | Included, fixed-point |
| Transport | Yours | LiteNetLib (UDP) |
| Join late, reconnect, spectate | No | Yes |
| Players | Two | More; its README names 2 to 4 for P2P action |
| Size | A few hundred lines you can read | A prebuilt DLL, plus adapter source |

**Use it when** the game is C#, needs more than two players or its own physics under rollback, and no gameplay is written yet.

**Do not use it when** the game is GDScript, uses Godot's physics for gameplay, is turn-based, trusts a server (use Nebula or
`SceneMultiplayer`), or already has a simulation. Moving one over means rewriting it on Klotho's types.

**How a game adopts it:**

1. Unzip the release's `addons/klotho/` into the game. Commit it.
2. Add `<Import Project="addons/klotho/Klotho.props" />` to the game's csproj. Keep `net10.0` and `Godot.NET.Sdk/4.8.0`.
   Klotho's docs and samples say `net8.0`; its DLL works from a `net10.0` game.
3. Put the simulation in one folder, and name it in `architecture.json`: `"simulation": ["Sim"]`, with
   `"nondeterministic-sim": "error"`. The rule leaves `addons/` out. Klotho's own
   analyzer also flags floats, in classes that use its types.
4. Run `doctor` and take the `assets.json` entry it offers. Add one each for LiteNetLib and Newtonsoft.Json, which it does not see.

**The kit's checks on a Klotho game.**

A short adapter puts Klotho behind the kit's interface, so `Record`, `Verify` and `SyncTest` run on it unchanged:

```csharp
sealed class KlothoSim(EcsSimulation sim) : IDeterministic<byte[], IReadOnlyList<ICommand>>
{
    readonly List<ICommand> _commands = [];
    public byte[] Save() => sim.SerializeFullState();
    public void Load(byte[] state) => sim.RestoreFromFullState(state);   // also clears Klotho's own snapshots: tests only
    public void Step(IReadOnlyList<ICommand> input) { _commands.Clear(); _commands.AddRange(input); sim.Tick(_commands); }
    public ulong Checksum() => (ulong)sim.GetStateHash();
}
```

Klotho has its own `SyncTestRunner`. Both ran on its verification systems plus one that reads input, 3,000 ticks, faults planted:

| Planted fault | Kit, depth 1 | Kit, depth 7 | Klotho, distance 1 | Klotho, distance 7 |
|---|---|---|---|---|
| None | passes | passes | passes | passes |
| A counter in a system's field, not in the state | tick 4 | tick 4 | tick 3 | tick 7 |
| A field refreshed every 8 ticks | **missed** | tick 4 | tick 8 | tick 8 |

**The two count differently.** Klotho goes back `checkDistance` ticks and runs one more than that, so `checkDistance: 6` re-runs
as many ticks as the kit's `depth: 7`. Do not copy the number from one to the other.

Keep both. Klotho's needs no adapter and can run in a development build. The kit's gives the replay check: with the input of tick 137
changed, `Verify` found it at the next checkpoint, tick 180.

Klotho's bundled verification program creates commands that no system in it reads, so it does not test
input. A game needs a SyncTest over a recorded session of its own.

Run on Linux with .NET 10 and Godot 4.8, December 2026: its P2P sample, with `net10.0` and SDK 4.8.0, passes the kit's build,
`validate`, `architecture` with `nondeterministic-sim` as an error, and `smoke`; 9,152 of its tests pass, and its hashes are equal
across runs and between Godot and plain .NET. Not run: a two-player match through the kit, Windows, macOS, ARM, and 0.22.0, which
came out since. Pin the version and put it in the replay's build id: a new one may change the hashes, and then old replays stop matching.

## Not confirmed

- Floats agreeing across machines in .NET (x64 against Arm64, JIT against NativeAOT on iOS); Arm64 was not run.
- Which library calls use `Vector<T>` internally (`TensorPrimitives`, LINQ `Sum` on some types).
- Why `Dictionary` order ignored the per-process string hash here; Microsoft's wording that the order is undefined
  (the page could not be fetched).
- Godot physics state being impossible to restore for rollback (no API exists; not tested). Box2D notes "a lot of
  internal state" in most engines.
- How Godot drops time past `max_physics_steps_per_frame`; float literal parsing being correctly rounded since .NET Core
  3.0.
- Photon Quantum details; Backdash and Rapier were not tried.
