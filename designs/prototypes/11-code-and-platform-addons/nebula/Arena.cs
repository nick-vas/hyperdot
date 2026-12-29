using System.Collections.Generic;
using Godot;
using Nebula;

public partial class Arena : NetNode3D
{
    static readonly PackedScene RunnerScene = GD.Load<PackedScene>("res://runner.tscn");

    public override void _WorldReady()
    {
        base._WorldReady();
        if (!NetRunner.IsServer) return;
        Network.CurrentWorld.OnPlayerJoined += (_, peerId) =>
        {
            var runner = RunnerScene.Instantiate<Runner>();
            Network.CurrentWorld.Spawn(runner, parent: Network, inputAuthority: NetRunner.Instance.GetPeer(peerId));
        };
    }
}
