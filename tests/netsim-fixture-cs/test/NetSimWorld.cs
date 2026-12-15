namespace NetSimCs.Tests;

using Godot;

// The fixture game's world on each peer: crates and players are its children. Clients broadcast Hit through the host.
public partial class NetSimWorld : Node2D
{
    public NetSim? Sim;

    [Rpc(MultiplayerApi.RpcMode.AnyPeer, TransferMode = MultiplayerPeer.TransferModeEnum.Reliable)]
    public void Hit(int seq) => Sim?.RpcRan(this, "hit", seq);

    /// <summary>Per peer id, the last "blip" its World received.</summary>
    public static readonly System.Collections.Generic.Dictionary<int, int> Blips = new();

    [Rpc(MultiplayerApi.RpcMode.Authority, TransferMode = MultiplayerPeer.TransferModeEnum.Unreliable)]
    public void Blip(int seq) => Blips[Multiplayer.GetUniqueId()] = seq;
}
