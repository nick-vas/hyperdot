#nullable enable
using Example.Core.Determinism;
using xpTURN.Klotho.Core;
using xpTURN.Klotho.Deterministic.Math;
using xpTURN.Klotho.DeterminismVerification;
using xpTURN.Klotho.ECS;
using KRandom = xpTURN.Klotho.Deterministic.Random.DeterministicRandom;

WarmupRegistry.RunAll();
var inputs = Inputs(3000);
Show("clean", null);
Show("counter in a field", new Counter());
Show("refreshed every 8 ticks", new Stale());
var a = new KlothoSim(Build(null)); var replay = DeterminismCheck.Record(a, inputs, 60);
Console.WriteLine($"replay on a fresh simulation: {DeterminismCheck.Verify(new KlothoSim(Build(null)), replay)?.ToString() ?? "matches"} at {replay.Checksums.Count} checkpoints");
var bad = inputs.ToList(); bad[137] = [Command(137, 5, FP64.One)];
Console.WriteLine($"input 137 changed: {DeterminismCheck.Verify(new KlothoSim(Build(null)), new Replay<IReadOnlyList<ICommand>>(bad, replay.Checksums, 60))?.ToString() ?? "NOT SEEN"}");

void Show(string name, object? extra)
{
    foreach (int depth in new[] { 1, 7 })
    {
        var clock = System.Diagnostics.Stopwatch.StartNew();
        var kit = DeterminismCheck.SyncTest(new KlothoSim(Build(extra)), inputs, depth);
        long ms = clock.ElapsedMilliseconds; clock.Restart();
        var runner = new SyncTestRunner(); int first = -1;
        runner.OnSyncError += f => { if (first < 0) first = f.Tick; };
        var sim = Build(extra); int start = sim.CurrentTick; runner.Initialize(sim, depth);
        for (int t = 0; t < inputs.Count && first < 0; t++) runner.RunTick(sim.CurrentTick, inputs[t]);
        Console.WriteLine($"{name}, depth {depth}: kit {(kit is null ? "pass" : $"tick {kit.Tick}")} ({ms} ms); Klotho {(first < 0 ? "pass" : $"tick {first}")} of {runner.TotalChecks} checks ({clock.ElapsedMilliseconds} ms)");
    }
}

static EcsSimulation Build(object? extra)
{
    var sim = new EcsSimulation(512, maxRollbackTicks: 10, deltaTimeMs: 25);
    sim.AddSystem(new Mover(), SystemPhase.PreUpdate);
    sim.AddSystem(new EntityLifecycleSystem(), SystemPhase.PreUpdate);
    sim.AddSystem(new ArithmeticStressSystem(), SystemPhase.Update);
    sim.AddSystem(new TrigStressSystem(), SystemPhase.PostUpdate);
    sim.AddSystem(new RandomStressSystem(), SystemPhase.LateUpdate);
    if (extra != null) sim.AddSystem(Activator.CreateInstance(extra.GetType())!, SystemPhase.LateUpdate);
    sim.Initialize();
    return sim;
}
static ICommand Command(int tick, int action, FP64 x) => new DeterminismTestCommand(1, tick, new FPVector3(x, FP64.Zero, FP64.Zero), action);
static List<IReadOnlyList<ICommand>> Inputs(int n)
{
    var rng = new KRandom(42);
    return Enumerable.Range(0, n).Select(t => (IReadOnlyList<ICommand>)new[] { Command(t, rng.NextInt(0, 10), rng.NextFixed(FP64.FromInt(-1), FP64.One)) }).ToList();
}

// The adapter a game copies: Klotho's simulation behind the kit's IDeterministic.
sealed class KlothoSim(EcsSimulation sim) : IDeterministic<byte[], IReadOnlyList<ICommand>>
{
    readonly List<ICommand> _commands = [];
    public byte[] Save() => sim.SerializeFullState();
    public void Load(byte[] state) => sim.RestoreFromFullState(state);
    public void Step(IReadOnlyList<ICommand> input) { _commands.Clear(); _commands.AddRange(input); sim.Tick(_commands); }
    public ulong Checksum() => (ulong)sim.GetStateHash();
}
