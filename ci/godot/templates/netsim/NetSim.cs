// Godot's high-level multiplayer (SceneMultiplayer, MultiplayerSpawner, MultiplayerSynchronizer, [Rpc]) for a host and
// clients in one process, over a simulated network with latency, jitter, loss, stalls and outages that come from one
// seed. Copy this file and NetSimPeer.cs into the game's test folder and use it from a test that runs inside Godot
// (gdUnit4's [RequireGodotRuntime], GoDotTest):
//
//   using var sim = new NetSim((SceneTree)Engine.GetMainLoop(), new NetSimSettings { Seed = 1, Latency = 0.05, Loss = 0.05 });
//   var host = sim.AddHost(BuildWorld);              // BuildWorld(Node branch) adds the game's nodes to a peer
//   var client = await sim.Join(BuildWorld);
//   await sim.Step(300, frame => MoveThings(host.Branch, sim.Delta));
//   AssertThat(sim.Differences("World", new Dictionary<string, double> { ["position"] = 0.01 })).IsEmpty();
//
// Each peer is a branch under the root with its own SceneMultiplayer (SceneTree.SetMultiplayer). Every frame the
// harness advances its own clock by 1 / FrameRate, delivers what is due, then polls the host and the clients in id
// order. Godot's own delta is real time: move game state by sim.Delta (or by frames) in the step callback, not by
// _Process's delta, or two runs of the same seed differ.
//
// What it cannot simulate: MultiplayerSynchronizer.ReplicationInterval and DeltaInterval, and SceneMultiplayer's
// AuthTimeout, are timed by the wall clock (OS.get_ticks_usec), which no script can fake. A synchronizer with an
// interval is reported in Problems unless the settings ask for ZeroIntervals, which sets them to 0 for the run and
// lists them in IntervalsZeroed; an AuthCallback is reported too. ENet itself (its real retransmit timing,
// fragmentation, sockets) is soak's job. Clients reach each other through the host (server relay), as with ENet.
#nullable enable
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using Godot;

public sealed record NetSimSettings
{
    public int Seed { get; init; } = 1;
    public double FrameRate { get; init; } = 60;
    /// <summary>One way, in seconds.</summary>
    public double Latency { get; init; } = 0.03;
    /// <summary>Extra delay of each packet, from 0 to this; unreliable packets can overtake each other.</summary>
    public double Jitter { get; init; }
    /// <summary>The share of packets lost. A reliable packet is never lost: each loss costs it a round trip.</summary>
    public double Loss { get; init; }
    /// <summary>How often a sender stalls for a moment (a congested route, Wi-Fi), holding everything it sends meanwhile.</summary>
    public double HiccupsPerSecond { get; init; }
    /// <summary>How long a stall lasts: from half this to this.</summary>
    public double HiccupSeconds { get; init; }
    /// <summary>A sender's upload in bytes a second, 0 for unlimited: what it sends queues behind what it is still sending.</summary>
    public double UploadBytesPerSecond { get; init; }
    /// <summary>How long a peer may be silent (an outage or a hitch) before the other end drops it. ENet takes 5 to 30 s.</summary>
    public double Timeout { get; init; } = 10;
    public bool ZeroIntervals { get; init; }
}

public sealed class NetSim : IDisposable
{
    /// <summary>ENet's default MTU: an unreliable message larger than this goes as fragments and is lost with any of them.</summary>
    public const int FragmentBytes = 1392;

    public readonly NetSimSettings Settings;
    public readonly SceneTree Tree;
    public int Frame { get; private set; }
    public double Now { get; private set; }
    /// <summary>The simulated length of a frame, 1 / FrameRate.</summary>
    public double Delta => 1.0 / Settings.FrameRate;
    public readonly SortedDictionary<int, NetSimPeer> Peers = new();
    public NetSimPeer Host { get; private set; } = null!;
    /// <summary>Every send: "frame from>to channel mode bytes hash", plus " lost" for one the network dropped.</summary>
    public readonly List<string> Sends = new();
    /// <summary>What the harness could not simulate or found wrong in the setup.</summary>
    public readonly List<string> Problems = new();
    public readonly List<string> IntervalsZeroed = new();

    public sealed class Stats { public long Bytes, Messages, Lost, LostBytes, Repeats; }

    readonly Random _rng;
    long _order;
    readonly List<(double At, long Order, int From, int To, byte[] Data, MultiplayerPeer.TransferModeEnum Mode, int Channel)> _inFlight = new();
    readonly List<(double At, long Order, int Target, bool Connect, int Remote)> _events = new();
    readonly Dictionary<string, double> _lastReliable = new();
    readonly Dictionary<string, long> _lastOrdered = new();
    readonly Dictionary<int, double> _sendingUntil = new();
    readonly Dictionary<int, (double Next, double Until)> _hiccups = new();
    readonly Dictionary<int, double> _down = new();
    readonly Dictionary<int, (double From, double Until, bool TimedOut)> _silent = new();
    readonly Dictionary<int, Stats> _stats = new();
    readonly Dictionary<int, HashSet<(int To, ulong Digest)>> _sentThisFrame = new();
    readonly List<MultiplayerSynchronizer> _synchronizers = new();
    readonly Dictionary<string, (int Frame, int Caller, int[] Knew)> _rpcCalls = new();
    readonly Dictionary<string, Dictionary<int, int>> _rpcRuns = new();
    readonly List<(NodePath Container, string Property)> _watch = new();
    readonly Dictionary<string, Variant> _lastValue = new();
    readonly Dictionary<string, int> _still = new();
    readonly HashSet<string> _reported = new();
    readonly SortedDictionary<string, int> _worstStuck = new(StringComparer.Ordinal);
    readonly bool _pollWas;
    readonly int _sleepWas;
    bool _disposed;

    public NetSim(SceneTree tree, NetSimSettings? settings = null)
    {
        Tree = tree;
        Settings = settings ?? new NetSimSettings();
        _rng = new Random(Settings.Seed);
        // The harness polls every peer itself, in a fixed order, and steps frames as fast as the machine allows: headless
        // Godot otherwise sleeps about 7 ms a frame (low processor mode).
        _pollWas = tree.MultiplayerPoll;
        tree.MultiplayerPoll = false;
        _sleepWas = OS.LowProcessorUsageModeSleepUsec;
        OS.LowProcessorUsageModeSleepUsec = 0;
        tree.NodeAdded += OnNodeAdded;
    }

    /// <summary>The host, peer 1. build(branch) adds the game's nodes; it runs once the branch has its SceneMultiplayer.</summary>
    public NetSimPeer AddHost(Action<Node>? build = null)
    {
        if (Peers.ContainsKey(1)) throw new InvalidOperationException("NetSim has a host already");
        Host = AddPeer(1, build);
        Host.JoinedFrame = Frame;
        return Host;
    }

    /// <summary>A client that starts joining now; Join also waits until it has.</summary>
    public NetSimPeer AddClient(Action<Node>? build = null)
    {
        if (!Peers.ContainsKey(1)) throw new InvalidOperationException("add the host before the clients");
        int id = 2;
        while (Peers.ContainsKey(id)) id++;
        var client = AddPeer(id, build);
        // The connection reaches both ends a latency later. It is not subject to loss or outages; what runs for real is
        // SceneMultiplayer admitting the peer and telling the others about it.
        QueueEvent(Now + Settings.Latency, id, true, 1);
        QueueEvent(Now + Settings.Latency, 1, true, id);
        return client;
    }

    /// <summary>Adds a client and steps until its SceneMultiplayer has the host, or maxFrames have passed (then it is in Problems).</summary>
    public async Task<NetSimPeer> Join(Action<Node>? build = null, int maxFrames = 600)
    {
        var client = AddClient(build);
        for (int i = 0; i < maxFrames && client.JoinedFrame < 0; i++) await Step();
        if (client.JoinedFrame < 0) Problems.Add($"peer {client.Id} did not join within {maxFrames} frames");
        return client;
    }

    /// <summary>Runs frames. beforeFrame(frame) runs first in each, as the game's own work for that frame (move things by
    /// Delta, spawn, call RPCs); then the network delivers what is due and every peer polls, host first.</summary>
    public async Task Step(int frames = 1, Action<int>? beforeFrame = null)
    {
        for (int i = 0; i < frames; i++)
        {
            Frame++;
            Now = Frame * Delta;
            _sentThisFrame.Clear();
            beforeFrame?.Invoke(Frame);
            CheckSynchronizers();
            CheckTimeouts();
            DeliverDue();
            foreach (var peer in Peers.Values.ToList())
            {
                bool paused = peer.IsPaused;
                peer.Branch.ProcessMode = paused ? Node.ProcessModeEnum.Disabled : Node.ProcessModeEnum.Inherit;
                if (!paused) peer.Api.Poll();
            }
            Observe();
            await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
        }
    }

    public Task RunSeconds(double seconds, Action<int>? beforeFrame = null) =>
        Step((int)Math.Ceiling(seconds * Settings.FrameRate), beforeFrame);

    /// <summary>Cuts every link of a peer for a while: unreliable packets are lost, reliable ones arrive once it is back.
    /// Longer than Timeout, and the host and the peer drop each other.</summary>
    public void Outage(NetSimPeer peer, double seconds)
    {
        _down[peer.Id] = Math.Max(DownUntil(peer.Id), Now + seconds);
        MarkSilent(peer.Id, seconds);
    }

    /// <summary>Freezes a peer for a while: it neither runs nor polls (a loading hitch, a debugger). What reaches it waits
    /// for it; longer than Timeout, and the host and the peer drop each other.</summary>
    public void Hitch(NetSimPeer peer, double seconds)
    {
        peer.PausedUntil = Math.Max(peer.PausedUntil, Now + seconds);
        MarkSilent(peer.Id, seconds);
    }

    /// <summary>A client leaving: as Multiplayer.MultiplayerPeer.Close() in the game; the host hears of it a latency later.</summary>
    public void Leave(NetSimPeer client) => client.Close();

    /// <summary>The host shutting down; every client hears of it a latency later.</summary>
    public void CloseHost() => Host.Close();

    public List<int> ConnectedIds() =>
        Peers.Values.Where(p => p.JoinedFrame >= 0 && p.LeftFrame < 0).Select(p => p.Id).ToList();

    /// <summary>Every send's description, hashed: the same seed and the same game give the same traffic.</summary>
    public string TrafficHash() =>
        Convert.ToHexString(System.Security.Cryptography.MD5.HashData(Encoding.UTF8.GetBytes(string.Join("\n", Sends)))).ToLowerInvariant();

    /// <summary>
    /// Every send to a peer, as the network carried it, up to but not including beforeFrame (-1: all of them): the check that
    /// nobody is sent a secret. Play the same match twice with only the secret changed (two votes swapped, two hands
    /// swapped) and compare what an observer who must not know was sent; a leak shows in the bytes, the size or the timing.
    /// A difference is a leak only when all three hold; each broken one makes a correct game differ:
    /// Loss, Jitter, HiccupsPerSecond and UploadBytesPerSecond are 0 (reported in Problems otherwise), since every peer draws
    /// from one random stream and queues for one upload, so more private traffic to one moves what the others get; the public results are the same in both
    /// runs (swapped votes still add up to the same); beforeFrame is the frame of the reveal, after which a correct game
    /// sends different values.
    /// </summary>
    public List<string> SentTo(NetSimPeer peer, int beforeFrame = -1)
    {
        if (Settings.Loss > 0 || Settings.Jitter > 0 || Settings.HiccupsPerSecond > 0 || Settings.UploadBytesPerSecond > 0)
            ReportOnce("SentTo: Loss, Jitter, HiccupsPerSecond and UploadBytesPerSecond must be 0, or a secret changes the network of peers it was not sent to");
        return Sends.TakeWhile(line => beforeFrame < 0 || int.Parse(line.AsSpan(0, line.IndexOf(' ')), System.Globalization.CultureInfo.InvariantCulture) < beforeFrame)
            .Where(line => line.Contains($">{peer.Id} c", StringComparison.Ordinal)).ToList();
    }

    /// <summary>Per sender: bytes and messages sent, lost (and their bytes), and repeats (the same bytes to the same peer again in the same frame).</summary>
    public IReadOnlyDictionary<int, Stats> Traffic => _stats;

    // --- Checks ------------------------------------------------------------------------------------------------------

    /// <summary>Every difference between peers under container (a path inside each branch): each child the host has, as
    /// its multiplayer authority has it, against every other connected peer's copy. properties maps a property to its
    /// tolerance (0 for exact). Also lists children missing on a peer, or present only there. Empty when the world agrees.</summary>
    public List<string> Differences(NodePath container, IReadOnlyDictionary<string, double> properties, int maxLines = 20)
    {
        var output = new List<string>();
        var hostRoot = Host.Branch.GetNodeOrNull(container);
        if (hostRoot == null) return new List<string> { $"the host has no {container}" };
        var ids = ConnectedIds();
        foreach (var node in hostRoot.GetChildren())
        {
            int authority = node.GetMultiplayerAuthority();
            var truthPeer = ids.Contains(authority) ? Peers[authority] : Host;
            var truth = truthPeer.Branch.GetNodeOrNull(container)?.GetNodeOrNull(node.Name.ToString());
            if (truth == null)
            {
                AddLine(output, $"{node.Name}: its authority, peer {authority}, does not have it", maxLines);
                continue;
            }
            foreach (int id in ids)
            {
                if (id == truthPeer.Id) continue;
                var seen = Peers[id].Branch.GetNodeOrNull(container)?.GetNodeOrNull(node.Name.ToString());
                if (seen == null)
                {
                    AddLine(output, $"{node.Name}: missing on peer {id}", maxLines);
                    continue;
                }
                foreach (var (property, tolerance) in properties)
                {
                    if (!HasProperty(truth, property))
                    {
                        AddLine(output, $"{node.Name} has no property '{property}'", maxLines);
                        continue;
                    }
                    var a = seen.Get(property);
                    var b = truth.Get(property);
                    if (!CloseEnough(a, b, tolerance))
                        AddLine(output, $"{node.Name} on peer {id}: {property} {a}, peer {truthPeer.Id} has {b}", maxLines);
                }
            }
        }
        foreach (int id in ids)
        {
            if (id == 1) continue;
            var root = Peers[id].Branch.GetNodeOrNull(container);
            if (root == null) continue;
            foreach (var node in root.GetChildren())
            {
                if (hostRoot.GetNodeOrNull(node.Name.ToString()) == null)
                    AddLine(output, $"{node.Name}: on peer {id} but not on the host", maxLines);
            }
        }
        return output;
    }

    /// <summary>Call where the game calls a reliable broadcast RPC (Rpc, not RpcId): which call it is and who made it.</summary>
    public void RpcCalled(Node caller, string method, int seq) =>
        _rpcCalls[$"{method}#{seq}"] = (Frame, caller.Multiplayer.GetUniqueId(), caller.Multiplayer.GetPeers());

    /// <summary>Call at the top of the RPC's handler on every peer.</summary>
    public void RpcRan(Node handler, string method, int seq)
    {
        var key = $"{method}#{seq}";
        if (!_rpcRuns.TryGetValue(key, out var runs)) _rpcRuns[key] = runs = new();
        int id = handler.Multiplayer.GetUniqueId();
        runs[id] = runs.GetValueOrDefault(id) + 1;
    }

    /// <summary>Broadcasts of method that did not run exactly once on every peer the caller knew when it called and that is
    /// still connected (the caller too when callLocal), or that ran more than once anywhere. A client's Rpc reaches only
    /// the peers its SceneMultiplayer knows: one that joined less than a round trip earlier, or whose announcement is held
    /// up by an outage, misses it, on ENet as here.</summary>
    public List<string> RpcProblems(string method, bool callLocal = false, int maxLines = 20)
    {
        var output = new List<string>();
        foreach (var (key, call) in _rpcCalls.Where(c => c.Key.Split('#')[0] == method).OrderBy(c => int.Parse(c.Key.Split('#')[1])))
        {
            var runs = _rpcRuns.GetValueOrDefault(key) ?? new();
            foreach (var peer in Peers.Values)
            {
                int count = runs.GetValueOrDefault(peer.Id);
                int expected = call.Knew.Contains(peer.Id) || (peer.Id == call.Caller && callLocal) ? 1 : 0;
                if (peer.LeftFrame >= 0 || (expected == 0 && count <= 1 && peer.Id != call.Caller)) continue;
                if (count != expected) AddLine(output, $"{key} ran {count} times on peer {peer.Id} (expected {expected})", maxLines);
            }
        }
        return output;
    }

    /// <summary>Watches property of every child of container: movement that never reaches someone shows in Stuck(). A node a
    /// peer does not have yet counts as standing still there: call ResetStuck() once the spawns have reached everyone.</summary>
    public void WatchMotion(NodePath container, string property = "position") => _watch.Add((container, property));

    /// <summary>Observer and node pairs that saw the node stand still for more than seconds of its authority moving it
    /// (frames it stood still for its authority too do not count).</summary>
    public List<string> Stuck(double seconds)
    {
        int limit = (int)(seconds * Settings.FrameRate);
        return _worstStuck.Where(e => e.Value > limit)
            .Select(e => $"peer {e.Key.Split('|')[0]} saw {e.Key.Split('|')[1]} stand still for {e.Value} frames while it moved").ToList();
    }

    public void ResetStuck() => _worstStuck.Clear();

    /// <summary>Frees every branch, then the peers and their SceneMultiplayers, and restores the tree. In this order
    /// nothing is left behind and no engine error is printed.</summary>
    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        Tree.NodeAdded -= OnNodeAdded;
        foreach (var peer in Peers.Values)
        {
            if (GodotObject.IsInstanceValid(peer.Branch)) peer.Branch.Free();
        }
        foreach (var peer in Peers.Values)
        {
            peer.Api.MultiplayerPeer = null;
            Tree.SetMultiplayer(null, new NodePath("/root/" + BranchName(peer.Id)));
            peer.Sim = null;
        }
        Peers.Clear();
        _inFlight.Clear();
        _synchronizers.Clear();
        Tree.MultiplayerPoll = _pollWas;
        OS.LowProcessorUsageModeSleepUsec = _sleepWas;
    }

    // --- The network -------------------------------------------------------------------------------------------------

    /// <summary>Called by NetSimPeer for each target of a packet.</summary>
    internal void SendPacket(NetSimPeer from, int to, byte[] data, MultiplayerPeer.TransferModeEnum mode, int channel)
    {
        int size = data.Length;
        bool reliable = mode == MultiplayerPeer.TransferModeEnum.Reliable;
        if (!_stats.TryGetValue(from.Id, out var stats)) _stats[from.Id] = stats = new Stats();
        ulong digest = Fnv1a(data);
        string line = $"{Frame} {from.Id}>{to} c{channel} {"uor"[(int)mode]} {size} {digest:x}";
        double downUntil = Math.Max(DownUntil(from.Id), DownUntil(to));
        int fragments = Math.Max(1, (size + FragmentBytes - 1) / FragmentBytes);
        double loss = Settings.Loss;
        if (!reliable)
        {
            double messageLoss = 1 - Math.Pow(1 - loss, fragments);
            double roll = loss > 0 ? _rng.NextDouble() : 1;
            if (downUntil > Now || roll < messageLoss)
            {
                Sends.Add(line + " lost");
                stats.Lost++;
                stats.LostBytes += size;
                return;
            }
        }
        Sends.Add(line);
        stats.Bytes += size;
        stats.Messages++;
        if (!_sentThisFrame.TryGetValue(from.Id, out var seen)) _sentThisFrame[from.Id] = seen = new();
        if (!seen.Add((to, digest))) stats.Repeats++;

        double at = Now + Settings.Latency + (Settings.Jitter > 0 ? _rng.NextDouble() * Settings.Jitter : 0);
        if (reliable && loss > 0)
        {
            // Each lost fragment is sent again a round trip later, and the message waits for its slowest fragment.
            int resends = 0;
            for (int f = 0; f < fragments; f++)
            {
                int tries = 0;
                while (tries < 50 && _rng.NextDouble() < loss) tries++;
                resends = Math.Max(resends, tries);
            }
            at += resends * 2 * Settings.Latency;
        }
        if (Settings.UploadBytesPerSecond > 0)
        {
            double start = Math.Max(Now, _sendingUntil.GetValueOrDefault(from.Id));
            double done = start + size / Settings.UploadBytesPerSecond;
            _sendingUntil[from.Id] = done;
            at += done - Now;
        }
        if (downUntil > Now) at = Math.Max(at, downUntil + Settings.Latency);
        at = Math.Max(at, HiccupEnds(from.Id) + Settings.Latency);
        string key = $"{from.Id}>{to}#{channel}";
        if (reliable)
        {
            // ENet keeps reliable order per channel: a later packet waits for an earlier one held back by loss.
            at = Math.Max(at, _lastReliable.GetValueOrDefault(key));
            _lastReliable[key] = at;
        }
        _inFlight.Add((at, ++_order, from.Id, to, data, mode, channel));
    }

    /// <summary>Called by NetSimPeer when it closes or drops a peer: the other end hears of it a latency later (at once if forced).</summary>
    internal void NotifyDisconnect(int from, int to, bool force = false)
    {
        QueueEvent(force ? Now : Now + Settings.Latency, to, false, from);
        if (from == 1 || to == 1)
        {
            int client = from == 1 ? to : from;
            if (Peers.TryGetValue(client, out var peer) && peer.LeftFrame < 0) peer.LeftFrame = Frame;
        }
    }

    // --- Inside ------------------------------------------------------------------------------------------------------

    NetSimPeer AddPeer(int id, Action<Node>? build)
    {
        var branch = new Node { Name = BranchName(id) };
        Tree.Root.AddChild(branch);
        var api = new SceneMultiplayer();
        Tree.SetMultiplayer(api, branch.GetPath());
        var peer = new NetSimPeer(id) { Sim = this, Branch = branch, Api = api };
        api.MultiplayerPeer = peer;
        if (id != 1)
        {
            api.ConnectedToServer += () => peer.JoinedFrame = Frame;
            api.ServerDisconnected += () => { if (peer.LeftFrame < 0) peer.LeftFrame = Frame; };
        }
        Peers[id] = peer;
        build?.Invoke(branch);
        if (api.AuthCallback.Delegate != null || api.AuthCallback.Target != null)
            Problems.Add($"peer {id} has an AuthCallback: its timeout runs on the wall clock");
        return peer;
    }

    static string BranchName(int id) => $"NetSimPeer{id}";

    void QueueEvent(double at, int target, bool connect, int remote) => _events.Add((at, ++_order, target, connect, remote));

    double DownUntil(int id) => _down.GetValueOrDefault(id);

    // A link between the host and a client is silent while either end is: an outage or a hitch on the host silences every
    // link, one on a client its own. Windows that touch merge, so the timeout counts from the first.
    void MarkSilent(int id, double seconds)
    {
        var clients = id != 1 ? new List<int> { id } : ConnectedIds().Where(other => other != 1).ToList();
        foreach (int client in clients)
        {
            if (!_silent.TryGetValue(client, out var window) || window.Until < Now)
                window = (Now, Now + seconds, false);
            else
                window.Until = Math.Max(window.Until, Now + seconds);
            _silent[client] = window;
        }
    }

    double HiccupEnds(int id)
    {
        if (Settings.HiccupsPerSecond <= 0) return 0;
        (double Next, double Until) h = _hiccups.TryGetValue(id, out var known) ? known : (Now + NextInterval(), 0.0);
        // Stalls come whether or not the peer sends: draw every one due by now, each starting where it was due.
        while (Now >= h.Next)
        {
            double length = Settings.HiccupSeconds * (0.5 + 0.5 * _rng.NextDouble());
            h = (h.Next + length + NextInterval(), h.Next + length);
        }
        _hiccups[id] = h;
        return h.Until > Now ? h.Until : 0;
    }

    double NextInterval() => -Math.Log(1 - _rng.NextDouble()) / Settings.HiccupsPerSecond;

    void CheckTimeouts()
    {
        foreach (var client in _silent.Keys.ToList())
        {
            var window = _silent[client];
            if (window.TimedOut || Now - window.From < Settings.Timeout || Now > window.Until + 1e-9) continue;
            _silent[client] = window with { TimedOut = true };
            // Both ends give up on a silent link: the host drops the client, the client loses the host.
            QueueEvent(Now, client, false, 1);
            QueueEvent(Now, 1, false, client);
            if (Peers.TryGetValue(client, out var peer) && peer.LeftFrame < 0) peer.LeftFrame = Frame;
        }
    }

    void DeliverDue()
    {
        _events.Sort((a, b) => a.At != b.At ? a.At.CompareTo(b.At) : a.Order.CompareTo(b.Order));
        while (_events.Count > 0 && _events[0].At <= Now + 1e-9)
        {
            var e = _events[0];
            _events.RemoveAt(0);
            // A client that closed before its connection reached the host never arrives there.
            if (e.Connect && Peers.TryGetValue(e.Remote, out var remote) && remote.Status == MultiplayerPeer.ConnectionStatus.Disconnected) continue;
            if (Peers.TryGetValue(e.Target, out var target)) target.QueueEvent(e.Connect, e.Remote);
        }
        if (_inFlight.Count == 0) return;
        _inFlight.Sort((a, b) => a.At != b.At ? a.At.CompareTo(b.At) : a.Order.CompareTo(b.Order));
        int due = 0;
        var held = new List<(double At, long Order, int From, int To, byte[] Data, MultiplayerPeer.TransferModeEnum Mode, int Channel)>();
        while (due < _inFlight.Count && _inFlight[due].At <= Now + 1e-9)
        {
            var p = _inFlight[due++];
            if (!Peers.TryGetValue(p.To, out var target) || !target.Connected.Contains(p.From)) continue;
            // An outage that began while the packet was on its way: unreliable ones are lost, reliable ones wait for it.
            double downUntil = Math.Max(DownUntil(p.From), DownUntil(p.To));
            if (downUntil > Now)
            {
                if (p.Mode == MultiplayerPeer.TransferModeEnum.Reliable) held.Add(p with { At = downUntil + Settings.Latency });
                else
                {
                    _stats[p.From].Lost++;
                    _stats[p.From].LostBytes += p.Data.Length;
                }
                continue;
            }
            if (p.Mode == MultiplayerPeer.TransferModeEnum.UnreliableOrdered)
            {
                string key = $"{p.From}>{p.To}#{p.Channel}";
                if (_lastOrdered.GetValueOrDefault(key) > p.Order) continue;
                _lastOrdered[key] = p.Order;
            }
            target.Inbox.Add((p.From, p.Data, p.Mode, p.Channel));
        }
        _inFlight.RemoveRange(0, due);
        _inFlight.AddRange(held);
    }

    void OnNodeAdded(Node node)
    {
        if (node is MultiplayerSynchronizer sync && Peers.Values.Any(p => p.Branch.IsAncestorOf(node)))
            _synchronizers.Add(sync);
    }

    void CheckSynchronizers()
    {
        _synchronizers.RemoveAll(s => !GodotObject.IsInstanceValid(s));
        foreach (var sync in _synchronizers)
        {
            if (sync.ReplicationInterval <= 0 && sync.DeltaInterval <= 0) continue;
            string where = sync.GetPath().ToString();
            if (Settings.ZeroIntervals)
            {
                sync.ReplicationInterval = 0;
                sync.DeltaInterval = 0;
                if (!IntervalsZeroed.Contains(where)) IntervalsZeroed.Add(where);
            }
            else
            {
                string line = $"{where} has ReplicationInterval {sync.ReplicationInterval} and DeltaInterval {sync.DeltaInterval}: Godot times them by the wall clock, so the run is neither repeatable nor fast. Set them to 0 in the test, or pass ZeroIntervals = true";
                if (!Problems.Contains(line)) Problems.Add(line);
            }
        }
    }

    void Observe()
    {
        if (_watch.Count == 0) return;
        var ids = ConnectedIds();
        foreach (var (container, property) in _watch)
        {
            var hostRoot = Host.Branch.GetNodeOrNull(container);
            if (hostRoot == null) continue;
            foreach (var node in hostRoot.GetChildren())
            {
                int authority = node.GetMultiplayerAuthority();
                if (!ids.Contains(authority)) continue;
                string name = node.Name.ToString();
                var truth = Peers[authority].Branch.GetNodeOrNull(container)?.GetNodeOrNull(name);
                if (truth != null && !HasProperty(truth, property))
                {
                    ReportOnce($"WatchMotion: {name} has no property '{property}'");
                    continue;
                }
                bool moved = Changed(authority, container, name, property);
                foreach (int id in ids)
                {
                    if (id == authority || Peers[id].IsPaused) continue;
                    string key = $"{id}|{container}/{name}|{property}";
                    // Only the frames its authority moved it count: a node that stops and starts again is not frozen.
                    if (Changed(id, container, name, property)) _still[key] = 0;
                    else if (moved)
                    {
                        _still[key] = _still.GetValueOrDefault(key) + 1;
                        string stuckKey = $"{id}|{container}/{name}";
                        _worstStuck[stuckKey] = Math.Max(_worstStuck.GetValueOrDefault(stuckKey), _still[key]);
                    }
                }
            }
        }
    }

    // Whether a peer's copy of a node's property changed since the last frame (missing counts as standing still).
    bool Changed(int id, NodePath container, string nodeName, string property)
    {
        var node = Peers[id].Branch.GetNodeOrNull(container)?.GetNodeOrNull(nodeName);
        if (node == null) return false;
        string key = $"{id}|{container}/{nodeName}|{property}";
        var value = node.Get(property);
        bool changed = _lastValue.TryGetValue(key, out var last) && !CloseEnough(value, last, 0);
        _lastValue[key] = value;
        return changed;
    }

    static bool CloseEnough(Variant a, Variant b, double tolerance)
    {
        if (a.VariantType != b.VariantType) return false;
        switch (a.VariantType)
        {
            case Variant.Type.Float:
            case Variant.Type.Int:
                return Math.Abs(a.AsDouble() - b.AsDouble()) <= tolerance;
            case Variant.Type.Vector2: return (a.AsVector2() - b.AsVector2()).Length() <= tolerance;
            case Variant.Type.Vector3: return (a.AsVector3() - b.AsVector3()).Length() <= tolerance;
            case Variant.Type.Vector4: return (a.AsVector4() - b.AsVector4()).Length() <= tolerance;
            case Variant.Type.Vector2I: return ((Vector2)(a.AsVector2I() - b.AsVector2I())).Length() <= tolerance;
            case Variant.Type.Vector3I: return ((Vector3)(a.AsVector3I() - b.AsVector3I())).Length() <= tolerance;
            case Variant.Type.Quaternion: return a.AsQuaternion().AngleTo(b.AsQuaternion()) <= tolerance;
            case Variant.Type.Transform2D:
            {
                var x = a.AsTransform2D();
                var y = b.AsTransform2D();
                return (x.Origin - y.Origin).Length() <= tolerance && Math.Abs(Mathf.AngleDifference(x.Rotation, y.Rotation)) <= tolerance;
            }
            case Variant.Type.Transform3D:
            {
                var x = a.AsTransform3D();
                var y = b.AsTransform3D();
                return (x.Origin - y.Origin).Length() <= tolerance && x.Basis.GetRotationQuaternion().AngleTo(y.Basis.GetRotationQuaternion()) <= tolerance;
            }
            case Variant.Type.Color:
            {
                var x = a.AsColor();
                var y = b.AsColor();
                return Math.Abs(x.R - y.R) <= tolerance && Math.Abs(x.G - y.G) <= tolerance && Math.Abs(x.B - y.B) <= tolerance && Math.Abs(x.A - y.A) <= tolerance;
            }
        }
        return GD.VarToStr(a) == GD.VarToStr(b);
    }

    void ReportOnce(string line)
    {
        if (_reported.Add(line)) Problems.Add(line);
    }

    // A property that holds a value exists; only a null one needs the (slower) property list.
    static bool HasProperty(GodotObject target, string property) =>
        target.Get(property).VariantType != Variant.Type.Nil || target.GetPropertyList().Any(p => p["name"].AsString() == property);

    static ulong Fnv1a(byte[] data)
    {
        ulong hash = 14695981039346656037UL;
        foreach (byte b in data) hash = (hash ^ b) * 1099511628211UL;
        return hash;
    }

    static void AddLine(List<string> output, string line, int maxLines)
    {
        if (output.Count < maxLines) output.Add(line);
        else if (output.Count == maxLines) output.Add("...");
    }
}
