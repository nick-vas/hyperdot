using System;
using Godot;

// The monitors `bench` reads after every frame (the performance skill's "zero garbage in the frame loop"), and the
// collection count, which lags: a game that allocates every frame can finish a 10 s run without one collection.
public partial class AllocationMonitors : Node
{
    static readonly StringName Allocated = "hyperdot/allocated_bytes";
    static readonly StringName AllocatedMain = "hyperdot/allocated_bytes_main";
    static readonly StringName Gen0 = "game/gc_gen0";

    public override void _Ready()
    {
        Performance.AddCustomMonitor(Allocated, Callable.From(() => GC.GetTotalAllocatedBytes(true)));
        Performance.AddCustomMonitor(AllocatedMain, Callable.From(() => GC.GetAllocatedBytesForCurrentThread()));
        Performance.AddCustomMonitor(Gen0, Callable.From(() => GC.CollectionCount(0)));
    }

    // Removed on exit, or the engine can crash calling into an unloaded assembly.
    public override void _ExitTree()
    {
        Performance.RemoveCustomMonitor(Allocated);
        Performance.RemoveCustomMonitor(AllocatedMain);
        Performance.RemoveCustomMonitor(Gen0);
    }
}
