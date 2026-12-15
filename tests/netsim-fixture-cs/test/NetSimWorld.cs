namespace NetSimCs.Tests;

using Godot;

// The fixture game's world on each peer: crates and players are its children. Clients broadcast Hit through the host.
public partial class NetSimWorld : Node2D
{
    public NetSim? Sim;

    [Rpc(MultiplayerApi.RpcMode.AnyPeer, TransferMode = MultiplayerPeer.TransferModeEnum.Reliable)]
    public void Hit(int seq) => Sim?.RpcRan(this, "hit", seq);
}
