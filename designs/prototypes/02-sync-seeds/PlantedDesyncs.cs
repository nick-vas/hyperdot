using System.Diagnostics;
using Example.Core.Determinism;
using Example.Core.Net;
using Xunit;

namespace Example.Core.Tests;

// The faults behind the table in design 02: on how many of 100 recorded matches SyncTest and RollbackTest find each one. Copy it beside
// RollbackTests.cs after RollbackTests.patch. The counts are exact, since matches and simulations are seeded; the clock and Random.Shared
// are left out of the assertions, as they differ from run to run.
public sealed partial class RollbackTests
{
    // Each a DuelSim with one planted fault. CPrev, CHash and CFloat are the same simulations without it.
    sealed class CounterSim : DuelSim { int _n; protected override long Reach(long a, long b) { if (b - a < 5_001 && D.Cool0 == 19 && D.Cool1 == 19) _n++; return _n; } }          // state missing, rare trigger
    sealed class PrevButtonSim : DuelSim { int _prev; public override void Step(FrameInputs<int> i) { bool edge = i.Player0 >= 3 && _prev < 3; _prev = i.Player0; bool hit = edge && D.X0 == 0; base.Step(i); if (hit) D = D with { Meter = D.Meter + 7 }; } }   // previous input kept outside, only read at the wall
    sealed class HashOrderSim : DuelSim {   // targets in a HashSet; Load rebuilds it sorted, play adds and removes
        readonly HashSet<int> _t = new();
        int Mask() { int m = 0; foreach (int v in _t) m |= 1 << v; return m; }
        public override Duel Save() => D with { Meter = D.Meter * 256 + Mask() };
        public override void Load(Duel s) { _t.Clear(); int m = (int)(((s.Meter % 256) + 256) % 256); for (int v = 0; v < 8; v++) if ((m >> v & 1) != 0) _t.Add(v); D = s with { Meter = (s.Meter - m) / 256 }; }
        protected override long Reach(long a, long b) {
            if (D.Cool0 == 20) _t.Add((int)((D.X0 / 900) & 7)); if (D.Cool1 == 20) _t.Remove((int)((D.X1 / 900) & 7));
            return b - a < 5_001 && _t.Count > 2 && D.Cool0 == 19 ? _t.First() : 0; } }
    sealed class ClockSim : DuelSim { protected override long Reach(long a, long b) => D.Cool0 == 19 && D.Cool1 == 19 && D.Hp0 < 300 ? Stopwatch.GetTimestamp() / 1000 % 4 : 0; }
    sealed class RandomSim : DuelSim { protected override long Reach(long a, long b) => D.Hp1 < 60 && D.Cool0 == 20 ? Random.Shared.Next(3) : 0; }
    sealed class FloatSaveSim : DuelSim {   // an angle kept as double, saved as float
        double _ang; public override Duel Save() => D with { Meter = BitConverter.SingleToInt32Bits((float)_ang) };
        public override void Load(Duel s) { _ang = BitConverter.Int32BitsToSingle((int)s.Meter); D = s with { Meter = 0 }; }
        public override void Step(FrameInputs<int> i) { _ang += 0.1 * (i.Player0 % 3 - 1) + 0.0007; base.Step(i); bool on = Math.Floor(_ang * 1000) % 64 == 0; D = D with { Meter = 0, Rng = on ? D.Rng ^ 1 : D.Rng }; }
        protected override long Reach(long a, long b) => 0; }
    sealed class CHash : DuelSim {   // as HashOrderSim, but its order is not read
        readonly HashSet<int> _t = new();
        int Mask() { int m = 0; foreach (int v in _t) m |= 1 << v; return m; }
        public override Duel Save() => D with { Meter = D.Meter * 256 + Mask() };
        public override void Load(Duel s) { _t.Clear(); int m = (int)(((s.Meter % 256) + 256) % 256); for (int v = 0; v < 8; v++) if ((m >> v & 1) != 0) _t.Add(v); D = s with { Meter = (s.Meter - m) / 256 }; }
        protected override long Reach(long a, long b) {
            if (D.Cool0 == 20) _t.Add((int)((D.X0 / 900) & 7)); if (D.Cool1 == 20) _t.Remove((int)((D.X1 / 900) & 7));
            return b - a < 5_001 && _t.Count > 2 && D.Cool0 == 19 ? _t.Min() : 0; } }
    sealed class CFloat : DuelSim {   // as FloatSaveSim, but saved as double
        double _ang; public override Duel Save() => D with { Meter = BitConverter.DoubleToInt64Bits(_ang) };
        public override void Load(Duel s) { _ang = BitConverter.Int64BitsToDouble(s.Meter); D = s with { Meter = 0 }; }
        public override void Step(FrameInputs<int> i) { _ang += 0.1 * (i.Player0 % 3 - 1) + 0.0007; base.Step(i); bool on = Math.Floor(_ang * 1000) % 64 == 0; D = D with { Meter = 0, Rng = on ? D.Rng ^ 1 : D.Rng }; }
        protected override long Reach(long a, long b) => 0; }
    sealed class LongPlaySim : DuelSim { int _r; public override void Step(FrameInputs<int> i) { int h = D.Hp0 + D.Hp1; base.Step(i); if (D.Hp0 + D.Hp1 > h) _r++; if (_r >= 5) D = D with { Meter = D.Meter + _r }; } }   // left-out round count, read from round 5
    sealed class WallHitSim : DuelSim { int _n; protected override long Reach(long a, long b) { if (a == 0 && b == 100_000 && D.Cool0 == 19 && D.Cool1 == 19) _n++; return _n; } }   // both at opposite walls, attacking on the same frame
    sealed class CPrev : DuelSim { public override void Step(FrameInputs<int> i) { int p = (int)(D.Meter & 7); bool hit = i.Player0 >= 3 && p < 3 && D.X0 == 0; base.Step(i); D = D with { Meter = ((D.Meter >> 3 << 3) + (hit ? 56 : 0)) | (long)i.Player0 }; } protected override long Reach(long a, long b) => 0; }
    sealed class FrameCacheSim : DuelSim { int _f = -1; long _v; protected override long Reach(long a, long b) { if (_f != D.Frame) { _f = D.Frame; _v = (b - a) / 1000; } return _v; } }   // cache keyed by frame, not cleared by Load

    static DuelSim Make(string fault) => fault switch
    {
        "Clean" => new DuelSim(), "CPrev" => new CPrev(), "CHash" => new CHash(), "CFloat" => new CFloat(),
        "Pose" => new PoseCacheSim(), "FrameTable" => new FrameTableSim(), "FrameCache" => new FrameCacheSim(), "Counter" => new CounterSim(),
        "WallHit" => new WallHitSim(), "HashOrder" => new HashOrderSim(), "PrevButton" => new PrevButtonSim(), "FloatSave" => new FloatSaveSim(),
        "LongPlay" => new LongPlaySim(), "Clock" => new ClockSim(), "Random" => new RandomSim(), _ => throw new ArgumentException(fault)
    };

    [Theory]
    [InlineData("Clean", 0, 0)]
    [InlineData("CPrev", 0, 0)]
    [InlineData("CHash", 0, 0)]
    [InlineData("CFloat", 0, 0)]
    [InlineData("Pose", 100, 100)]
    [InlineData("FrameTable", 0, 100)]
    [InlineData("FrameCache", 0, 100)]
    [InlineData("Counter", 35, 76)]
    [InlineData("WallHit", 7, 8)]
    [InlineData("HashOrder", 83, 100)]
    [InlineData("PrevButton", 100, 100)]
    [InlineData("FloatSave", 90, 85)]
    [InlineData("LongPlay", 100, 43)]
    [InlineData("Clock", -1, -1)]
    [InlineData("Random", -1, -1)]
    public void EachFaultIsFoundByTheCheckMeantForIt(string fault, int bySync, int byRollback)
    {
        int sync = 0, rollback = 0, seed = -1;
        for (int s = 0; s < 100; s++)
        {
            var inputs = Inputs(3600, s);
            if (DeterminismCheck.SyncTest(Make(fault), inputs, 7) is not null) sync++;
            if (DeterminismCheck.RollbackTest(() => Make(fault), inputs, 7) is null) continue;
            rollback++;
            if (seed < 0) seed = s;
        }
        string reduced = "";
        if (seed >= 0)
        {
            bool Fails(IReadOnlyList<FrameInputs<int>> i) => DeterminismCheck.RollbackTest(() => Make(fault), i, 7) is not null;
            var few = DeterminismCheck.Reduce(Inputs(3600, seed), Fails);
            reduced = $", seed {seed} reduced to {few.Count} frames, which fail {Enumerable.Range(0, 20).Count(_ => Fails(few))} times of 20";
        }
        output.WriteLine($"{fault}: SyncTest {sync}, RollbackTest {rollback}{reduced}");
        if (bySync >= 0) Assert.Equal((bySync, byRollback), (sync, rollback));
    }
}
