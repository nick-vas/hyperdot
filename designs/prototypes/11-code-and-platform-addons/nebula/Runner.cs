using System.Runtime.InteropServices;
using Godot;
using Nebula;

[StructLayout(LayoutKind.Sequential, Pack = 1)]
public struct RunInput { public sbyte Move; }

public partial class Runner : NetNode3D
{
    [NetProperty] public int X { get; set; }

    public Runner() => Network.InitializeInput<RunInput>();

    public override void _WorldReady() { base._WorldReady(); AddToGroup("runner"); }

    public override void _PhysicsProcess(double delta)
    {
        if (NetRunner.IsClient && Network.IsCurrentOwner) Network.SetInput(new RunInput { Move = 1 });
    }

    public override void _NetworkProcess(int tick)
    {
        base._NetworkProcess(tick);
        if (NetRunner.IsServer) X += Mathf.Clamp(Network.GetInput<RunInput>().Move, -1, 1);   // never trust the client's step
    }
}
