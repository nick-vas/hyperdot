#nullable enable
namespace WorldCs.Tests;

using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using GdUnit4;
using Godot;
using static GdUnit4.Assertions;

// The C# twins of the world templates, as tests/Test-World.ps1 runs the GDScript ones: ChunkStreamer's square at rest, a
// step that frees nothing, a border crossed back and forth without reloads, the synchronous mode and the floating
// origin; RoadRibbon's sections, width, UVs, faces and trims.
[TestSuite]
[RequireGodotRuntime]
public class WorldTest
{
    const float Size = 32;

    static SceneTree Tree => (SceneTree)Engine.GetMainLoop();

    static void MakeChunks()
    {
        DirAccess.MakeDirRecursiveAbsolute("res://chunks");
        for (int z = -3; z <= 3; z++)
        {
            for (int x = -3; x <= 12; x++)
            {
                string path = $"res://chunks/chunk_{x}_{z}.tscn";
                if (ResourceLoader.Exists(path)) continue;
                var chunk = new Node3D { Name = $"Chunk_{x}_{z}" };
                var packed = new PackedScene();
                packed.Pack(chunk);
                ResourceSaver.Save(packed, path);
                chunk.Free();
            }
        }
    }

    static ChunkStreamer Streamer(Node3D target, bool threaded = true) => new()
    {
        Target = target, ChunkSize = Size, ChunkPath = "res://chunks/chunk_{0}_{1}.tscn", LoadRadius = 1, UnloadRadius = 2, Threaded = threaded,
    };

    static async Task Settle(ChunkStreamer streamer)
    {
        for (int i = 0; i < 600; i++)
        {
            await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
            if (i >= 2 && streamer.Waiting == 0) return;
        }
    }

    static string Coords(ChunkStreamer streamer) =>
        string.Join(" ", streamer.Loaded.Keys.OrderBy(c => c.X).ThenBy(c => c.Y).Select(c => $"{c.X},{c.Y}"));

    [TestCase(Timeout = 60000)]
    public async Task StreamerKeepsItsSquare()
    {
        MakeChunks();
        var target = new Node3D { Position = new Vector3(16, 0, 16) };
        Tree.Root.AddChild(target);
        ChunkStreamer streamer = Streamer(target);
        int loads = 0, frees = 0, mostPerFrame = 0;
        streamer.ChunkLoaded += (_, _) => loads++;
        streamer.ChunkUnloaded += _ => frees++;
        Tree.Root.AddChild(streamer);
        AssertThat(streamer.SetupDone()).IsFalse();
        for (int i = 0; i < 600 && !(streamer.Loaded.Count == 9 && streamer.Waiting == 0); i++)
        {
            int before = loads;
            await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
            mostPerFrame = System.Math.Max(mostPerFrame, loads - before);
        }
        AssertThat(Coords(streamer)).IsEqual("-1,-1 -1,0 -1,1 0,-1 0,0 0,1 1,-1 1,0 1,1");
        AssertThat(mostPerFrame).IsEqual(1);
        AssertThat(streamer.SetupDone()).IsTrue();
        streamer.Target = null;
        AssertThat(streamer.SetupDone()).IsFalse();
        streamer.Target = target;

        target.Position = new Vector3(48, 0, 16);
        await Settle(streamer);
        AssertThat(loads).IsEqual(12);
        AssertThat(frees).IsEqual(0);

        target.Position = new Vector3(65, 0, 16);
        await Settle(streamer);
        int loadsBefore = loads, freesBefore = frees;
        for (int i = 0; i < 40; i++)
        {
            target.Position = new Vector3(i % 2 == 0 ? 63 : 65, 0, 16);
            await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
            await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
        }
        await Settle(streamer);
        AssertThat(loads - loadsBefore).IsEqual(0);
        AssertThat(frees - freesBefore).IsEqual(0);
        streamer.Free();
        target.Free();

        var syncTarget = new Node3D { Position = new Vector3(16, 0, 16) };
        Tree.Root.AddChild(syncTarget);
        ChunkStreamer sync = Streamer(syncTarget, false);
        Tree.Root.AddChild(sync);
        await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
        AssertThat(sync.Loaded.Count).IsEqual(9);
        sync.Free();
        syncTarget.Free();
    }

    [TestCase(Timeout = 60000)]
    public async Task OriginShiftsByWholeChunks()
    {
        MakeChunks();
        var target = new Node3D { Position = new Vector3(16, 0, 16) };
        Tree.Root.AddChild(target);
        var other = new Node3D { Position = new Vector3(200, 0, 0) };
        other.AddToGroup("floating_origin");
        Tree.Root.AddChild(other);
        ChunkStreamer streamer = Streamer(target);
        streamer.OriginShiftDistance = 100;
        var shifts = new List<float>();
        streamer.OriginShifted += shift => shifts.Add(shift.X);
        Tree.Root.AddChild(streamer);
        await Settle(streamer);
        target.Position = new Vector3(150, 0, 16);
        await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
        await Settle(streamer);
        AssertThat(string.Join(",", shifts)).IsEqual("160");
        AssertThat(target.Position.X).IsEqual(-10f);
        AssertThat(streamer.TargetWorldPosition().X).IsEqual(150f);
        AssertThat(other.Position.X).IsEqual(40f);
        AssertThat(streamer.Loaded.TryGetValue(new Vector2I(4, 0), out Node? chunk)).IsTrue();
        AssertThat(((Node3D)chunk!).GlobalPosition.X).IsEqual(-32f);
        streamer.Free();
        target.Free();
        other.Free();
    }

    [TestCase(Timeout = 60000)]
    public async Task NestedNodesShiftOnce()
    {
        MakeChunks();
        var player = new Node3D { Position = new Vector3(16, 0, 16) };
        player.AddToGroup("floating_origin");
        Tree.Root.AddChild(player);
        var camera = new Node3D { Position = new Vector3(0, 2, 0) };
        player.AddChild(camera);
        ChunkStreamer streamer = Streamer(camera);
        streamer.OriginShiftDistance = 100;
        Tree.Root.AddChild(streamer);
        await Settle(streamer);
        player.Position = new Vector3(150, 0, 16);
        await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
        await Settle(streamer);
        AssertThat(player.Position.X).IsEqual(-10f);
        AssertThat(camera.Position.X).IsEqual(0f);
        AssertThat(streamer.TargetWorldPosition().X).IsEqual(150f);
        streamer.Free();
        player.Free();
    }

    [TestCase(Timeout = 60000)]
    public async Task FreedChunkReloadsAndFreedTargetStops()
    {
        MakeChunks();
        var target = new Node3D { Position = new Vector3(16, 0, 16) };
        Tree.Root.AddChild(target);
        ChunkStreamer streamer = Streamer(target);
        Tree.Root.AddChild(streamer);
        await Settle(streamer);
        streamer.Loaded[new Vector2I(1, 0)].Free();
        for (int i = 0; i < 5; i++) await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
        await Settle(streamer);
        AssertThat(GodotObject.IsInstanceValid(streamer.Loaded.GetValueOrDefault(new Vector2I(1, 0)))).IsTrue();
        AssertThat(streamer.Loaded.Count).IsEqual(9);
        target.Free();
        for (int i = 0; i < 5; i++) await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
        AssertThat(streamer.Loaded.Count).IsEqual(9);
        streamer.Free();
    }

    [TestCase]
    public void RoadRibbonFollowsItsCurve()
    {
        var straight = new Curve3D();
        straight.AddPoint(Vector3.Zero);
        straight.AddPoint(new Vector3(0, 0, -100));
        ArrayMesh mesh = RoadRibbon.Build(straight, 6);
        Godot.Collections.Array arrays = mesh.SurfaceGetArrays(0);
        Vector3[] vertices = arrays[(int)Mesh.ArrayType.Vertex].AsVector3Array();
        Vector2[] uvs = arrays[(int)Mesh.ArrayType.TexUV].AsVector2Array();
        AssertThat(vertices.Length).IsEqual(202);
        for (int i = 0; i < vertices.Length; i += 2) AssertThat((vertices[i + 1] - vertices[i]).Length()).IsEqualApprox(6f, 0.001f);
        AssertThat(uvs[^1].Y).IsEqualApprox(25f, 0.001f);
        // Godot's own normals from the winding: up when the top is the front face.
        var tool = new SurfaceTool();
        tool.CreateFrom(mesh, 0);
        tool.GenerateNormals();
        Vector3[] normals = tool.Commit().SurfaceGetArrays(0)[(int)Mesh.ArrayType.Normal].AsVector3Array();
        AssertThat(normals.Count(n => n.Dot(Vector3.Up) < 0.99f)).IsEqual(0);

        Vector3[] trimmed = RoadRibbon.Build(straight, 6, 1, 4, 5, 5).SurfaceGetArrays(0)[(int)Mesh.ArrayType.Vertex].AsVector3Array();
        AssertThat(trimmed[0].Lerp(trimmed[1], 0.5f).Z).IsEqualApprox(-5f, 0.001f);
        AssertThat(trimmed[^2].Lerp(trimmed[^1], 0.5f).Z).IsEqualApprox(-95f, 0.001f);
        AssertThat(RoadRibbon.Build(straight, 6, 1, 4, 49.6f, 50).GetSurfaceCount()).IsEqual(0);
    }
}
