// One game's end of a NetSim network: SceneMultiplayer sends and reads through it. Copy it into the game's test folder
// with NetSim.cs; tests never use it directly (NetSim.AddHost and NetSim.Join make one per branch).
#nullable enable
using System.Collections.Generic;
using Godot;

public partial class NetSimPeer : MultiplayerPeerExtension
{
    public NetSim? Sim;
    public int Id;
    /// <summary>The branch of the scene tree this peer's game runs in, and its SceneMultiplayer.</summary>
    public Node Branch = null!;
    public SceneMultiplayer Api = null!;
    /// <summary>The frame its SceneMultiplayer had the host (a client) or started (the host); -1 before that.</summary>
    public int JoinedFrame = -1;
    /// <summary>A client: the frame it left or lost the host; -1 while it is connected. The host keeps -1 (it closes, it does not leave).</summary>
    public int LeftFrame = -1;
    public double PausedUntil;

    internal readonly List<(int From, byte[] Data, TransferModeEnum Mode, int Channel)> Inbox = new();
    internal readonly List<int> Connected = new();
    ConnectionStatus _status = ConnectionStatus.Disconnected;
    int _target;
    TransferModeEnum _mode = TransferModeEnum.Reliable;
    int _channel;
    List<(bool Connect, int Remote)> _events = new();

    public NetSimPeer() { }

    public NetSimPeer(int id)
    {
        Id = id;
        _status = id == 1 ? ConnectionStatus.Connected : ConnectionStatus.Connecting;
    }

    internal ConnectionStatus Status => _status;

    public bool IsPaused => Sim != null && PausedUntil > Sim.Now;

    /// <summary>Called by NetSim when a connection or a disconnection reaches this end.</summary>
    internal void QueueEvent(bool connect, int remote) => _events.Add((connect, remote));

    public override void _Poll()
    {
        var events = _events;
        _events = new();
        foreach (var (connect, remote) in events)
        {
            if (connect)
            {
                if (_status == ConnectionStatus.Disconnected) continue;
                if (!Connected.Contains(remote)) Connected.Add(remote);
                _status = ConnectionStatus.Connected;
                EmitSignal(MultiplayerPeer.SignalName.PeerConnected, (long)remote);
            }
            else if (Connected.Remove(remote))
            {
                Inbox.RemoveAll(p => p.From == remote);
                EmitSignal(MultiplayerPeer.SignalName.PeerDisconnected, (long)remote);
                if (Id != 1 && remote == 1)
                {
                    // A client without its host is disconnected: SceneMultiplayer then emits ServerDisconnected.
                    _status = ConnectionStatus.Disconnected;
                    Inbox.Clear();
                }
            }
        }
    }

    public override int _GetAvailablePacketCount() => Inbox.Count;

    public override byte[] _GetPacketScript()
    {
        var data = Inbox[0].Data;
        Inbox.RemoveAt(0);
        return data;
    }

    public override int _GetPacketPeer() => Inbox[0].From;
    public override TransferModeEnum _GetPacketMode() => Inbox[0].Mode;
    public override int _GetPacketChannel() => Inbox[0].Channel;

    public override Error _PutPacketScript(byte[] buffer)
    {
        if (_status != ConnectionStatus.Connected || Sim == null) return Error.Unconfigured;
        foreach (var remote in Connected)
        {
            if (_target == 0 || _target == remote || (_target < 0 && -_target != remote))
                Sim.SendPacket(this, remote, buffer, _mode, _channel);
        }
        return Error.Ok;
    }

    public override void _SetTargetPeer(int peer) => _target = peer;
    public override void _SetTransferMode(TransferModeEnum mode) => _mode = mode;
    public override TransferModeEnum _GetTransferMode() => _mode;
    public override void _SetTransferChannel(int channel) => _channel = channel;
    public override int _GetTransferChannel() => _channel;
    public override int _GetUniqueId() => Id;
    public override bool _IsServer() => Id == 1;
    public override bool _IsServerRelaySupported() => true;
    public override ConnectionStatus _GetConnectionStatus() => _status;
    public override int _GetMaxPacketSize() => 1 << 24;

    public override void _Close()
    {
        if (_status == ConnectionStatus.Disconnected) return;
        _status = ConnectionStatus.Disconnected;
        if (Sim != null)
        {
            foreach (var remote in Connected) Sim.NotifyDisconnect(Id, remote);
        }
        Connected.Clear();
        Inbox.Clear();
        _events.Clear();
    }

    public override void _DisconnectPeer(int peer, bool force)
    {
        // SceneMultiplayer.DisconnectPeer has already forgotten the peer and emitted nothing; the other end finds out a
        // latency later (at once with force, as ENet's disconnect_now).
        if (!Connected.Remove(peer)) return;
        Inbox.RemoveAll(p => p.From == peer);
        Sim?.NotifyDisconnect(Id, peer, force);
    }

    public override bool _IsRefusingNewConnections() => false;
    public override void _SetRefuseNewConnections(bool enable) { }
}
