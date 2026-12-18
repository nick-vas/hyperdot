#nullable enable
namespace AudioSpaceCs.Tests;

using System.Collections.Generic;
using System.Threading.Tasks;
using GdUnit4;
using Godot;
using static GdUnit4.Assertions;

// The C# twins of the audio templates, as tests/Test-AudioSpace.ps1 runs the GDScript ones: Footsteps over five floors that
// each name their surface another way (metadata, a GridMap item, a group, a physics material, nothing) and a gap, and
// Soundscape keeping its one-shots inside its intervals, distances and heights, the same with one seed.
[TestSuite]
[RequireGodotRuntime]
public class AudioPatternsTest
{
    static SceneTree Tree => (SceneTree)Engine.GetMainLoop();

    static readonly string[] Surfaces = { "grass", "wood", "stone", "metal", "default" };

    static AudioStreamWav Tone(bool loop = false)
    {
        var stream = new AudioStreamWav { Format = AudioStreamWav.FormatEnum.Format16Bits, MixRate = 22050, Data = new byte[4410] };
        if (loop)
        {
            stream.LoopMode = AudioStreamWav.LoopModeEnum.Forward;
            stream.LoopEnd = 2205;
        }
        return stream;
    }

    static StaticBody3D Floor(Node parent, float fromX, float toX)
    {
        var body = new StaticBody3D { Position = new Vector3((fromX + toX) / 2, -0.5f, 0) };
        body.AddChild(new CollisionShape3D { Shape = new BoxShape3D { Size = new Vector3(toX - fromX, 1, 4) } });
        parent.AddChild(body);
        return body;
    }

    static string Expected(float x) => x switch
    {
        < 4 => "grass",
        < 8 => "wood",
        < 12 => "stone",
        < 16 => "metal",
        < 20 => "default",
        < 22 => "",
        _ => "grass",
    };

    [TestCase(Timeout = 60000)]
    public async Task FootstepsFollowTheGround()
    {
        var world = new Node3D();
        Tree.Root.AddChild(world);
        Floor(world, 0, 4).SetMeta("surface", "grass");
        var library = new MeshLibrary();
        library.CreateItem(0);
        library.SetItemName(0, "wood");
        library.SetItemShapes(0, new Godot.Collections.Array { new BoxShape3D { Size = new Vector3(2, 2, 2) }, Transform3D.Identity });
        var grid = new GridMap { MeshLibrary = library, CellSize = new Vector3(2, 2, 2) };
        world.AddChild(grid);
        foreach (int x in new[] { 2, 3 })
        {
            foreach (int z in new[] { -1, 0 }) grid.SetCellItem(new Vector3I(x, -1, z), 0);
        }
        Floor(world, 8, 12).AddToGroup("stone");
        Floor(world, 12, 16).PhysicsMaterialOverride = new PhysicsMaterial { ResourceName = "metal" };
        Floor(world, 16, 20);
        Floor(world, 22, 26).SetMeta("surface", "grass");

        var walker = new Node3D { Position = new Vector3(0, 0, 0.2f) };
        world.AddChild(walker);
        var player = new AudioStreamPlayer3D();
        walker.AddChild(player);
        var feet = new Footsteps { Player = player };
        var streams = new Dictionary<string, AudioStream>();
        foreach (string surface in Surfaces)
        {
            streams[surface] = Tone();
            feet.Sounds[surface] = streams[surface];
        }
        walker.AddChild(feet);
        var wrong = new List<string>();
        int steps = 0;
        feet.Stepped += surface =>
        {
            steps++;
            string expected = Expected(walker.Position.X);
            if (surface.ToString() != expected || player.Stream != streams[expected]) wrong.Add($"{walker.Position.X:0.00}: {surface}");
        };
        for (int i = 0; i < 10; i++) await Tree.ToSignal(Tree, SceneTree.SignalName.PhysicsFrame);
        while (walker.Position.X < 25.5f)
        {
            walker.Position += new Vector3(0.1f, 0, 0);
            await Tree.ToSignal(Tree, SceneTree.SignalName.PhysicsFrame);
        }
        world.QueueFree();
        AssertThat(wrong).IsEmpty();
        // 23.5 m of floor at a 0.7 m stride, none over the 2 m gap.
        AssertThat(steps).IsBetween(31, 34);
        AssertThat(Footsteps.SurfaceOf(null!, Vector3.Zero, new List<StringName>()).ToString()).IsEqual("default");
    }

    [TestCase(Timeout = 60000)]
    public async Task SoundscapeKeepsItsRanges()
    {
        var camera = new Camera3D { Position = new Vector3(3, 1.5f, -2) };
        Tree.Root.AddChild(camera);
        camera.MakeCurrent();
        var runs = new List<List<(float Distance, float Height, ulong Frame)>>();
        var scapes = new List<Soundscape>();
        for (int copy = 0; copy < 2; copy++)
        {
            var scape = new Soundscape
            {
                RandomSeed = 7, IntervalMin = 0.2f, IntervalMax = 0.5f,
                Beds = new Godot.Collections.Array<AudioStream> { Tone(true) },
                OneShots = new Godot.Collections.Array<AudioStream> { Tone(), Tone(), Tone() },
            };
            var shots = new List<(float, float, ulong)>();
            runs.Add(shots);
            scape.Played += (stream, at) =>
            {
                Vector3 offset = at - camera.GlobalPosition;
                shots.Add((new Vector2(offset.X, offset.Z).Length(), offset.Y, Engine.GetProcessFrames()));
            };
            Tree.Root.AddChild(scape);
            scapes.Add(scape);
        }
        ulong start = Engine.GetProcessFrames();
        double started = Time.GetTicksMsec();
        while (Time.GetTicksMsec() - started < 6000) await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
        bool bedsPlaying = scapes.TrueForAll(s => s.BedPlayers.Count == 1 && s.BedPlayers[0].Playing);
        foreach (Soundscape scape in scapes) scape.QueueFree();
        camera.QueueFree();

        List<(float Distance, float Height, ulong Frame)> first = runs[0];
        AssertThat(first.Count).IsBetween(10, 31);
        AssertThat(bedsPlaying).IsTrue();
        foreach ((float distance, float height, ulong _) in first)
        {
            AssertThat(distance).IsBetween(4.999f, 20.001f);
            AssertThat(height).IsBetween(-0.001f, 6.001f);
        }
        AssertThat(runs[1].Count).IsEqual(first.Count);
        for (int i = 0; i < first.Count; i++)
        {
            AssertThat(runs[1][i].Distance).IsEqual(first[i].Distance);
            AssertThat(runs[1][i].Height).IsEqual(first[i].Height);
        }
        AssertThat(start).IsGreater(0ul);
    }
}
