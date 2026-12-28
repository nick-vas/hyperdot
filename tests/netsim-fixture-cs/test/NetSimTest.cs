namespace NetSimCs.Tests;

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading.Tasks;
using GdUnit4;
using Godot;
using static GdUnit4.Assertions;

// The netsim harness's C# twin on the game of tests/netsim-fixture: the host spawns crates and moves them, each client
// owns a player and moves it, everything through MultiplayerSpawner and MultiplayerSynchronizer, and clients broadcast
// reliable RPCs through the host.
[TestSuite]
[RequireGodotRuntime]
public class NetSimTest
{
    NetSim? _sim;
    NetSim Sim => _sim!;

    static SceneTree Tree => (SceneTree)Engine.GetMainLoop();

    static string Lines(IEnumerable<string> lines) => string.Join("; ", lines);

    // Asserts a list of findings is empty, with the findings on the failure's first line (the one the kit reports).
    static void AssertNone(IReadOnlyCollection<string> found, string what = "") =>
        AssertThat(found.Count).OverrideFailureMessage($"{what}{(what == "" ? "" : ": ")}{string.Join("; ", found)}").IsEqual(0);

    static readonly Dictionary<string, double> Properties = new() { ["position"] = 0.01, ["rotation"] = 0.0001 };

    [AfterTest]
    public void DisposeSim()
    {
        _sim?.Dispose();
        _sim = null;
        NetSimWorld.Blips.Clear();
    }

    // --- The game ----------------------------------------------------------------------------------------------------

    void BuildWorld(Node branch)
    {
        branch.AddChild(new NetSimWorld { Name = "World", Sim = _sim });
        var spawner = new MultiplayerSpawner
        {
            Name = "Spawner",
            SpawnPath = new NodePath("../World"),
            SpawnFunction = Callable.From((Godot.Collections.Array data) => MakeThing(data)),
        };
        branch.AddChild(spawner);
    }

    // data: ["crate", n] (the host's) or ["player", peer id] (owned by that peer).
    static Node MakeThing(Godot.Collections.Array data)
    {
        bool player = data[0].AsString() == "player";
        int n = data[1].AsInt32();
        var node = new Node2D { Name = (player ? "Player" : "Crate") + n };
        var config = new SceneReplicationConfig();
        config.AddProperty(".:position");
        config.PropertySetReplicationMode(".:position", SceneReplicationConfig.ReplicationMode.Always);
        config.AddProperty(".:rotation");
        config.PropertySetSpawn(".:rotation", true);
        config.PropertySetReplicationMode(".:rotation", SceneReplicationConfig.ReplicationMode.OnChange);
        node.AddChild(new MultiplayerSynchronizer { Name = "Sync", ReplicationConfig = config, RootPath = new NodePath("..") });
        if (player) node.SetMultiplayerAuthority(n, true);
        return node;
    }

    static NetSimWorld World(NetSimPeer peer) => peer.Branch.GetNode<NetSimWorld>("World");
    static MultiplayerSpawner Spawner(NetSimPeer peer) => peer.Branch.GetNode<MultiplayerSpawner>("Spawner");

    // The host's crates: one spawned every 20 frames up to frame 200, every crate moving one pixel a frame (by Delta,
    // not Godot's delta), turning now and then, and the oldest freed every 50 frames.
    void Crates(int frame)
    {
        var hostWorld = World(Sim.Host);
        if (frame > 200) return;
        if (frame % 20 == 0) Spawner(Sim.Host).Spawn(new Godot.Collections.Array { "crate", frame });
        if (frame % 50 == 0 && hostWorld.GetChildCount() > 1) hostWorld.GetChild(0).QueueFree();
        foreach (var crate in hostWorld.GetChildren().OfType<Node2D>().Where(c => c.Name.ToString().StartsWith("Crate")))
        {
            crate.Position += new Vector2((float)(60 * Sim.Delta), 0);
            if (frame % 37 == 0) crate.Rotation += 0.5f;
        }
    }

    // Each client moves its own player on a circle.
    void Players(int frame)
    {
        foreach (int id in Sim.ConnectedIds())
        {
            if (id == 1 || Sim.Peers[id].IsPaused) continue;
            if (World(Sim.Peers[id]).GetNodeOrNull($"Player{id}") is Node2D player)
            {
                double t = frame * Sim.Delta + id;
                player.Position = new Vector2((float)Math.Cos(t), (float)Math.Sin(t)) * 200 + new Vector2(id * 1000, 0);
            }
        }
    }

    async Task<NetSim> CrateRun(int seed, double loss)
    {
        _sim = new NetSim(Tree, new NetSimSettings { Seed = seed, Latency = 0.05, Jitter = 0.02, Loss = loss });
        Sim.AddHost(BuildWorld);
        await Sim.Join(BuildWorld);
        await Sim.Join(BuildWorld);
        await Sim.Step(100, Crates);
        await Sim.Join(BuildWorld);         // a late joiner, while crates come and go
        await Sim.Step(200, Crates);
        await Sim.Step(60);                 // a second to settle
        return Sim;
    }

    // --- Scenarios ---------------------------------------------------------------------------------------------------

    [TestCase]
    public async Task Same_seed_same_traffic()
    {
        string first = (await CrateRun(1, 0.05)).TrafficHash();
        DisposeSim();
        string second = (await CrateRun(1, 0.05)).TrafficHash();
        DisposeSim();
        string other = (await CrateRun(2, 0.05)).TrafficHash();
        AssertThat(second).OverrideFailureMessage("the same seed gives the same traffic").IsEqual(first);
        AssertThat(other).OverrideFailureMessage("another seed gives other traffic").IsNotEqual(first);
    }

    [TestCase]
    public async Task Late_joiner_gets_the_world_as_it_is()
    {
        await CrateRun(1, 0.2);
        AssertNone(Sim.Problems);
        AssertThat(World(Sim.Peers[4]).GetChildCount()).IsEqual(World(Sim.Host).GetChildCount());
        AssertNone(Sim.Differences("World", Properties));
    }

    [TestCase]
    public async Task Unsynced_property_is_caught()
    {
        await CrateRun(1, 0.05);
        foreach (var crate in World(Sim.Host).GetChildren().OfType<Node2D>()) crate.Scale = new Vector2(1.5f, 1.5f);
        await Sim.Step(30);
        var found = Sim.Differences("World", new Dictionary<string, double> { ["scale"] = 0 });
        AssertThat(found.Count).IsGreater(0);
        AssertThat(found[0]).Contains("scale");
    }

    [TestCase]
    public async Task Reliable_broadcast_runs_once_on_every_peer_the_caller_knew()
    {
        _sim = new NetSim(Tree, new NetSimSettings { Seed = 3, Latency = 0.04, Jitter = 0.03, Loss = 0.05 });
        Sim.AddHost(BuildWorld);
        await Sim.Join(BuildWorld);
        var third = await Sim.Join(BuildWorld);
        int seq = 0;
        void Broadcast(int frame)
        {
            if (frame % 7 != 0) return;
            foreach (int id in Sim.ConnectedIds())
            {
                if (id == 1 || Sim.Peers[id].IsPaused) continue;
                seq++;
                var world = World(Sim.Peers[id]);
                Sim.RpcCalled(world, "hit", seq);
                world.Rpc(NetSimWorld.MethodName.Hit, seq);   // a client broadcast goes through the host
            }
        }
        await Sim.Step(60, Broadcast);
        Sim.Outage(third, 2.0);
        await Sim.Step(60, Broadcast);
        Sim.AddClient(BuildWorld);           // joins while the calls go on
        await Sim.Step(180, Broadcast);
        await Sim.Step(60);
        AssertThat(seq).IsGreater(60);
        AssertNone(Sim.RpcProblems("hit"));
    }

    [TestCase]
    public async Task Moving_players_never_freeze()
    {
        _sim = new NetSim(Tree, new NetSimSettings { Seed = 4, Latency = 0.05, Jitter = 0.02, Loss = 0.05 });
        Sim.AddHost(BuildWorld);
        for (int i = 0; i < 3; i++)
        {
            var client = await Sim.Join(BuildWorld);
            Spawner(Sim.Host).Spawn(new Godot.Collections.Array { "player", client.Id });
        }
        Sim.WatchMotion("World");
        await Sim.Step(60, Players);
        Sim.ResetStuck();
        await Sim.Step(300, Players);
        AssertNone(Sim.Stuck(0.25), "no one sees a moving player stand still for a quarter second");
        // The check notices a freeze: an outage stops one player for everyone else.
        Sim.Outage(Sim.Peers[2], 1.0);
        await Sim.Step(120, Players);
        AssertThat(Sim.Stuck(0.5).Count).IsGreater(0);
    }

    [TestCase]
    public async Task Players_that_stop_and_start_are_not_frozen()
    {
        _sim = new NetSim(Tree, new NetSimSettings { Seed = 11, Latency = 0.05, Jitter = 0.02, Loss = 0.05 });
        Sim.AddHost(BuildWorld);
        for (int i = 0; i < 2; i++)
        {
            var client = await Sim.Join(BuildWorld);
            Spawner(Sim.Host).Spawn(new Godot.Collections.Array { "player", client.Id });
        }
        Sim.WatchMotion("World");
        await Sim.Step(60, Players);
        Sim.ResetStuck();                    // the spawns have reached everyone
        await Sim.Step(360, frame => { if (frame / 60 % 2 == 0) Players(frame); });   // a second walking, a second standing
        AssertNone(Sim.Stuck(0.25), "standing still with its authority is not a freeze");
    }

    [TestCase]
    public async Task Misspelled_property_is_reported()
    {
        _sim = new NetSim(Tree, new NetSimSettings { Seed = 12 });
        Sim.AddHost(BuildWorld);
        await Sim.Join(BuildWorld);
        Spawner(Sim.Host).Spawn(new Godot.Collections.Array { "crate", 1 });
        await Sim.Step(10);
        AssertThat(Lines(Sim.Differences("World", new Dictionary<string, double> { ["postion"] = 0 }))).IsEqual("Crate1 has no property 'postion'");
        Sim.WatchMotion("World", "postion");
        await Sim.Step(2);
        AssertThat(Lines(Sim.Problems)).IsEqual("WatchMotion: Crate1 has no property 'postion'");
    }

    [TestCase]
    public async Task Outage_then_recovery()
    {
        _sim = new NetSim(Tree, new NetSimSettings { Seed = 5, Latency = 0.05, Loss = 0.05, Timeout = 10 });
        Sim.AddHost(BuildWorld);
        var client = await Sim.Join(BuildWorld);
        await Sim.Join(BuildWorld);
        await Sim.Step(60, Crates);
        Sim.Outage(client, 5.0);
        await Sim.Step(400, Crates);
        await Sim.Step(60);
        AssertThat(Sim.ConnectedIds()).ContainsExactly(1, 2, 3);
        AssertNone(Sim.Differences("World", Properties));
    }

    [TestCase]
    public async Task Outage_past_the_timeout_disconnects()
    {
        _sim = new NetSim(Tree, new NetSimSettings { Seed = 6, Latency = 0.05, Timeout = 5 });
        Sim.AddHost(BuildWorld);
        var client = await Sim.Join(BuildWorld);
        bool lost = false;
        client.Api.ServerDisconnected += () => lost = true;
        await Sim.Step(30);
        Sim.Outage(client, 8.0);
        await Sim.RunSeconds(6.0);
        AssertThat(lost).OverrideFailureMessage("the client lost the host").IsTrue();
        AssertThat(Sim.Host.Api.GetPeers()).NotContains(client.Id);
    }

    [TestCase]
    public async Task Outages_at_both_ends_add_up_to_a_timeout()
    {
        _sim = new NetSim(Tree, new NetSimSettings { Seed = 13, Latency = 0.05, Timeout = 5 });
        Sim.AddHost(BuildWorld);
        var client = await Sim.Join(BuildWorld);
        bool lost = false;
        client.Api.ServerDisconnected += () => lost = true;
        Sim.Outage(Sim.Host, 4.0);
        await Sim.RunSeconds(3.0);
        Sim.Outage(client, 4.0);             // the link stays silent from 0 to 7 s
        await Sim.RunSeconds(3.0);
        AssertThat(lost).OverrideFailureMessage("a link silent for longer than the timeout drops, whichever end went quiet").IsTrue();
    }

    [TestCase]
    public async Task Outage_catches_packets_on_their_way()
    {
        _sim = new NetSim(Tree, new NetSimSettings { Seed = 14, Latency = 0.1 });
        Sim.AddHost(BuildWorld);
        var client = await Sim.Join(BuildWorld);
        await Sim.Step(10);
        World(Sim.Host).Rpc(NetSimWorld.MethodName.Blip, 1);
        Sim.Outage(client, 1.0);             // the packet left just before the outage
        await Sim.RunSeconds(2.0);
        AssertThat(NetSimWorld.Blips.ContainsKey(client.Id)).OverrideFailureMessage("an unreliable packet on its way when the link went down is lost").IsFalse();
        World(Sim.Host).Rpc(NetSimWorld.MethodName.Blip, 2);
        await Sim.Step(10);
        AssertThat(NetSimWorld.Blips.GetValueOrDefault(client.Id)).IsEqual(2);
    }

    [TestCase]
    public async Task Stalls_and_a_slow_upload_settle()
    {
        var hashes = new List<string>();
        for (int run = 0; run < 2; run++)
        {
            _sim = new NetSim(Tree, new NetSimSettings { Seed = 15, Latency = 0.05, Loss = 0.05, HiccupsPerSecond = 0.5, HiccupSeconds = 0.3, UploadBytesPerSecond = 20000 });
            Sim.AddHost(BuildWorld);
            await Sim.Join(BuildWorld);
            await Sim.Join(BuildWorld);
            await Sim.Step(260, Crates);
            await Sim.Step(90);
            AssertNone(Sim.Differences("World", Properties));
            hashes.Add(Sim.TrafficHash());
            DisposeSim();
        }
        AssertThat(hashes[1]).OverrideFailureMessage("stalls and the upload queue come from the seed too").IsEqual(hashes[0]);
    }

    [TestCase]
    public async Task Client_that_leaves_while_joining_never_arrives()
    {
        _sim = new NetSim(Tree, new NetSimSettings { Seed = 16, Latency = 0.05 });
        Sim.AddHost(BuildWorld);
        var quitter = Sim.AddClient(BuildWorld);
        Sim.Leave(quitter);                  // before its connection reached the host
        await Sim.Step(30);
        AssertThat(Sim.Host.Api.GetPeers().Length).OverrideFailureMessage("the host never saw it").IsEqual(0);
        AssertThat(Sim.ConnectedIds()).ContainsExactly(1);
    }

    [TestCase]
    public async Task Client_hitch_under_the_timeout_recovers()
    {
        _sim = new NetSim(Tree, new NetSimSettings { Seed = 7, Latency = 0.05, Loss = 0.02 });
        Sim.AddHost(BuildWorld);
        var client = await Sim.Join(BuildWorld);
        await Sim.Step(60, Crates);
        Sim.Hitch(client, 1.0);
        await Sim.Step(120, Crates);
        await Sim.Step(60);
        AssertThat(Sim.ConnectedIds()).ContainsExactly(1, 2);
        AssertNone(Sim.Differences("World", Properties));
    }

    [TestCase]
    public async Task Client_leaves()
    {
        _sim = new NetSim(Tree, new NetSimSettings { Seed = 8, Latency = 0.05 });
        Sim.AddHost(BuildWorld);
        var leaving = await Sim.Join(BuildWorld);
        var staying = await Sim.Join(BuildWorld);
        var gone = new List<long>();
        Sim.Host.Api.PeerDisconnected += id => gone.Add(id);
        await Sim.Step(30);
        Sim.Leave(leaving);
        await Sim.Step(30);
        AssertThat(gone).ContainsExactly((long)leaving.Id);
        AssertThat(Sim.Host.Api.GetPeers()).ContainsExactly(staying.Id);
        AssertThat(staying.Api.GetPeers()).OverrideFailureMessage("the other client heard it through the host").ContainsExactly(1);
    }

    [TestCase]
    public async Task Host_closes()
    {
        _sim = new NetSim(Tree, new NetSimSettings { Seed = 9, Latency = 0.05 });
        Sim.AddHost(BuildWorld);
        var lost = new List<int>();
        for (int i = 0; i < 2; i++)
        {
            var client = await Sim.Join(BuildWorld);
            client.Api.ServerDisconnected += () => lost.Add(client.Id);
        }
        await Sim.Step(30);
        Sim.CloseHost();
        await Sim.Step(30);
        AssertThat(lost.OrderBy(id => id).ToList()).ContainsExactly(2, 3);
        AssertThat(Sim.ConnectedIds()).ContainsExactly(1);
    }

    [TestCase]
    public async Task Synchronizer_interval_is_refused()
    {
        _sim = new NetSim(Tree, new NetSimSettings { Seed = 10 });
        Sim.AddHost(BuildWorld);
        await Sim.Join(BuildWorld);
        Spawner(Sim.Host).Spawn(new Godot.Collections.Array { "crate", 1 });
        World(Sim.Host).GetNode<MultiplayerSynchronizer>("Crate1/Sync").ReplicationInterval = 0.05;
        await Sim.Step(10);
        AssertThat(Sim.Problems.Count).IsEqual(1);
        AssertThat(Sim.Problems[0]).Contains("wall clock");
        DisposeSim();

        _sim = new NetSim(Tree, new NetSimSettings { Seed = 10, ZeroIntervals = true });
        Sim.AddHost(BuildWorld);
        await Sim.Join(BuildWorld);
        Spawner(Sim.Host).Spawn(new Godot.Collections.Array { "crate", 1 });
        World(Sim.Host).GetNode<MultiplayerSynchronizer>("Crate1/Sync").ReplicationInterval = 0.05;
        await Sim.Step(10);
        AssertNone(Sim.Problems);
        AssertThat(Sim.IntervalsZeroed.Count).IsEqual(1);
    }

    // A round of a card game on the host: peers 2 and 3 hold a hidden vote each, everyone sees only the total, peer 4 watches.
    // game: "correct", "reveal" (the hands are shown to everyone at frame Reveal), "broadcast" (the bug: hands go to
    // everyone and the HUD hides them), "timing" (the bug: a message goes out only when one vote is higher), "chatty"
    // (correct, but the bigger vote's owner gets more private messages).
    const int Reveal = 60;

    async Task<(string Sent, int Count, string Problems)> RoundSentToObserver(string game, int[] votes, int beforeFrame = -1, double loss = 0)
    {
        _sim = new NetSim(Tree, new NetSimSettings { Seed = 21, Latency = 0.03, Loss = loss, Jitter = loss > 0 ? 0.02 : 0 });
        Sim.AddHost(BuildWorld);
        for (int i = 0; i < 3; i++) await Sim.Join(BuildWorld);
        var table = World(Sim.Host);
        int start = Sim.Frame;
        await Sim.Step(90, frame =>
        {
            int at = frame - start;
            for (int i = 0; i < 2; i++)
            {
                if (at == 10 && game == "broadcast" || at == Reveal && game == "reveal") table.Rpc(NetSimWorld.MethodName.Hand, i, votes[i]);
                else if (at == 10) table.RpcId(2 + i, NetSimWorld.MethodName.Hand, i, votes[i]);
                if (at == 25 && game == "chatty") for (int n = 0; n < votes[i]; n++) table.RpcId(2 + i, NetSimWorld.MethodName.Note, n);
            }
            if (at == 20 && game == "timing" && votes[0] > votes[1]) table.Rpc(NetSimWorld.MethodName.Blip, 0);
            if (at == 40) table.Rpc(NetSimWorld.MethodName.Total, votes[0] + votes[1]);
            if (at > 40 && at % 5 == 0) table.Rpc(NetSimWorld.MethodName.Blip, at);
        });
        var sent = Sim.SentTo(Sim.Peers[4], beforeFrame >= 0 ? start + beforeFrame : -1);
        var problems = Lines(Sim.Problems);
        DisposeSim();
        return (Lines(sent), sent.Count, problems);
    }

    [TestCase("correct", false, false)]
    [TestCase("reveal", true, false)]
    [TestCase("broadcast", true, true)]
    [TestCase("timing", true, true)]
    [TestCase("chatty", false, false)]
    public async Task Secret_sent_to_an_observer_is_found(string game, bool wholeDiffers, bool beforeDiffers)
    {
        var whole = await RoundSentToObserver(game, new[] { 2, 5 });
        AssertThat(whole.Count).IsGreater(5);
        AssertThat(whole != await RoundSentToObserver(game, new[] { 5, 2 })).OverrideFailureMessage($"{game}: the whole match differs: not {wholeDiffers}").IsEqual(wholeDiffers);
        var before = await RoundSentToObserver(game, new[] { 2, 5 }, Reveal);
        AssertThat(before.Count).IsLess(whole.Count);
        AssertThat(before != await RoundSentToObserver(game, new[] { 5, 2 }, Reveal)).OverrideFailureMessage($"{game}: differs before the reveal: not {beforeDiffers}").IsEqual(beforeDiffers);
        AssertThat(before.Problems).IsEqual("");
    }

    [TestCase]
    public async Task Secret_check_on_a_lossy_network_is_reported()
    {
        var lossy = await RoundSentToObserver("chatty", new[] { 2, 5 }, Reveal, loss: 0.2);
        AssertThat(lossy.Problems).StartsWith("SentTo: Loss, Jitter");
    }

    [TestCase]
    public async Task Seven_hundred_frames_are_fast()
    {
        var watch = Stopwatch.StartNew();
        await CrateRun(1, 0.05);
        await Sim.Step(340);
        AssertThat(watch.ElapsedMilliseconds).OverrideFailureMessage($"{Sim.Frame} frames took {watch.ElapsedMilliseconds} ms").IsLess(3000);
    }
}
