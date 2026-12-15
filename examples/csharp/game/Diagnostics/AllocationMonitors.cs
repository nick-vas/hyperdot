namespace Example.Diagnostics;

using System;
using Godot;

/// <summary>
/// The monitors <c>hyperdot.ps1 bench</c> reads after every measured frame to report what each one allocates, and to fail
/// with <c>-MaxAllocBytesPerFrame</c>: <c>hyperdot/allocated_bytes</c> counts every thread, <c>hyperdot/allocated_bytes_main</c>
/// the main thread alone. The gen-0 collection count is kept for the debugger: it lags, since a game that allocates a little
/// every frame can finish a whole run without one collection. An autoload, so every scene has them.
/// </summary>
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

    // Removed on exit, or the engine can call into an unloaded assembly.
    public override void _ExitTree()
    {
        Performance.RemoveCustomMonitor(Allocated);
        Performance.RemoveCustomMonitor(AllocatedMain);
        Performance.RemoveCustomMonitor(Gen0);
    }
}
