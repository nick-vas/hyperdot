using Example.Core.Determinism;
using Godot;
public partial class Main : Node
{
    public override void _Ready()
    {
        var inputs = Enumerable.Range(0, 600).Select(t => new[] { 1, 2, 0, -2, -1 }[t / 17 % 5]).ToArray();
        foreach (int depth in new[] { 1, 7 })
        {
            var holder = new Node(); AddChild(holder);
            var sim = new SgSim(holder, 60); ulong t0 = Time.GetTicksMsec();
            var d = DeterminismCheck.SyncTest(sim, inputs, depth);
            GD.Print($"@@ C# depth {depth}: {(d is null ? "same" : d.ToString())} ({Time.GetTicksMsec() - t0} ms, {sim.Hits} hits)");
            holder.Free();
        }
        var a = new Node(); AddChild(a); var r = DeterminismCheck.Record(new SgSim(a, 60), inputs); a.Free();
        var b = new Node(); AddChild(b); GD.Print($"@@ C# replay: {DeterminismCheck.Verify(new SgSim(b, 60), r)?.ToString() ?? "same"}  final {r.Checksums[600]:x}");
        GetTree().Quit();
    }
}
