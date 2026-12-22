// A world streamed in chunks (#418), the C# twin of chunk_streamer.gd: a grid of chunk scenes around a target (the player,
// or its camera), loaded on a background thread as the target nears them and freed as it leaves, so a big world never
// sits in memory at once and crossing into a new chunk does not stall a frame. .agents/skills/world/SKILL.md.
//
// Each chunk is a scene at ChunkPath (chunk_{0}_{1}.tscn, its x and z on the grid), its origin at the chunk's corner with
// the lowest x and z; a missing file is an empty chunk. Chunks within LoadRadius of the target's chunk load (nearest
// first, though a load can finish after a farther one's); a chunk is freed only past UnloadRadius, so walking back and forth across a border does not reload it. Loads
// run on a thread (ResourceLoader.LoadThreadedRequest); what is left on the main thread, instancing and adding the scene,
// is spread over frames, MaxAddsPerFrame at a time.
//
// With OriginShiftDistance above 0 the world keeps its origin near the target (a floating origin): when the target is
// farther than that from it, this node, the target and every node in the "floating_origin" group move back by a whole
// number of chunks, and OriginShifted tells the rest. Chunks are children of this node, so they move with it.
#nullable enable
using System;
using System.Collections.Generic;
using System.Globalization;
using Godot;

[GlobalClass]
public partial class ChunkStreamer : Node3D
{
    [Signal] public delegate void ChunkLoadedEventHandler(Vector2I coord, Node chunk);
    [Signal] public delegate void ChunkUnloadedEventHandler(Vector2I coord);
    [Signal] public delegate void OriginShiftedEventHandler(Vector3 shift);

    static readonly StringName FloatingOrigin = "floating_origin";

    /// <summary>What the chunks stream around.</summary>
    [Export] public Node3D? Target { get; set; }

    /// <summary>The width of a chunk, in metres.</summary>
    [Export] public float ChunkSize { get; set; } = 64.0f;

    /// <summary>The chunk scenes, with {0} for the chunk's x and {1} for its z on the grid.</summary>
    [Export] public string ChunkPath { get; set; } = "res://world/chunks/chunk_{0}_{1}.tscn";

    /// <summary>Chunks to each side of the target's chunk that are loaded: 2 is a 5 x 5 square.</summary>
    [Export] public int LoadRadius { get; set; } = 2;

    /// <summary>Chunks to each side past which a loaded chunk is freed; above LoadRadius (the hysteresis).</summary>
    [Export] public int UnloadRadius { get; set; } = 3;

    /// <summary>Chunk scenes added to the tree per frame, the part of a load that stays on the main thread.</summary>
    [Export] public int MaxAddsPerFrame { get; set; } = 1;

    /// <summary>Off: each chunk loads on the main thread when it is needed, a hitch at each border.</summary>
    [Export] public bool Threaded { get; set; } = true;

    /// <summary>Metres from the origin past which the world shifts back to it; 0 for never.</summary>
    [Export] public float OriginShiftDistance { get; set; }

    /// <summary>Where this node's origin is in the world: the sum of the shifts.</summary>
    public Vector3 OriginOffset { get; private set; }

    public Dictionary<Vector2I, Node> Loaded { get; } = new();

    /// <summary>Loads requested and not yet collected, and loads collected and not yet added.</summary>
    public int Waiting => _pending.Count + _readyScenes.Count;

    /// <summary>Whether every chunk within LoadRadius of the target is in the tree, or has no file: not without a target,
    /// which streams nothing. placement_check.gd waits for it before it checks a level.</summary>
    public bool SetupDone()
    {
        if (!IsInstanceValid(Target)) return false;
        Vector2I centre = ChunkOf(TargetWorldPosition());
        return _offsets.TrueForAll(offset => Loaded.ContainsKey(centre + offset) || _missing.Contains(centre + offset));
    }

    readonly Dictionary<Vector2I, string> _pending = new();
    readonly List<(Vector2I Coord, PackedScene Scene)> _readyScenes = new();
    readonly HashSet<Vector2I> _missing = new();
    readonly List<Vector2I> _offsets = new();

    public override void _Ready()
    {
        if (UnloadRadius <= LoadRadius)
        {
            GD.PushWarning($"ChunkStreamer: UnloadRadius must be above LoadRadius; using {LoadRadius + 1}");
            UnloadRadius = LoadRadius + 1;
        }
        for (int z = -LoadRadius; z <= LoadRadius; z++)
        {
            for (int x = -LoadRadius; x <= LoadRadius; x++) _offsets.Add(new Vector2I(x, z));
        }
        _offsets.Sort((a, b) => a.LengthSquared().CompareTo(b.LengthSquared()));
    }

    /// <summary>The grid cell of a point in the world (not shifted by the floating origin).</summary>
    public Vector2I ChunkOf(Vector3 world) => new(Mathf.FloorToInt(world.X / ChunkSize), Mathf.FloorToInt(world.Z / ChunkSize));

    /// <summary>The target's position in the world, the floating origin's shifts added back.</summary>
    public Vector3 TargetWorldPosition() => (IsInstanceValid(Target) ? Target!.GlobalPosition : Vector3.Zero) + OriginOffset;

    public override void _Process(double delta)
    {
        // A freed target is not null in C#: IsInstanceValid, as GDScript's null check sees it.
        if (Target == null || !IsInstanceValid(Target)) return;
        ForgetFreed();
        ShiftOrigin(Target);
        Vector2I centre = ChunkOf(TargetWorldPosition());
        Request(centre);
        Collect(centre);
        Add(centre);
        Unload(centre);
    }

    void Request(Vector2I centre)
    {
        foreach (Vector2I offset in _offsets)
        {
            Vector2I coord = centre + offset;
            if (Loaded.ContainsKey(coord) || _pending.ContainsKey(coord) || _missing.Contains(coord) || _readyScenes.Exists(e => e.Coord == coord)) continue;
            // The invariant culture: some locales write a minus sign other than '-', which no file name has.
            string path = string.Format(CultureInfo.InvariantCulture, ChunkPath, coord.X, coord.Y);
            if (!ResourceLoader.Exists(path))
            {
                _missing.Add(coord);
                continue;
            }
            if (Threaded)
            {
                if (ResourceLoader.LoadThreadedRequest(path) == Error.Ok) _pending[coord] = path;
                else _missing.Add(coord);
            }
            else if (GD.Load<PackedScene>(path) is PackedScene scene) Place(coord, scene);
            else _missing.Add(coord);
        }
    }

    void Collect(Vector2I centre)
    {
        foreach (Vector2I coord in new List<Vector2I>(_pending.Keys))
        {
            string path = _pending[coord];
            ResourceLoader.ThreadLoadStatus status = ResourceLoader.LoadThreadedGetStatus(path);
            if (status == ResourceLoader.ThreadLoadStatus.InProgress) continue;
            _pending.Remove(coord);
            // Taken whatever the status, which also ends the loader's record of the request.
            PackedScene? scene = ResourceLoader.LoadThreadedGet(path) as PackedScene;
            if (scene == null)
            {
                GD.PushWarning($"ChunkStreamer: {path} did not load");
                _missing.Add(coord);
            }
            else if (Distance(coord, centre) <= UnloadRadius) _readyScenes.Add((coord, scene));
        }
    }

    void Add(Vector2I centre)
    {
        _readyScenes.Sort((a, b) => Distance(a.Coord, centre).CompareTo(Distance(b.Coord, centre)));
        int added = 0;
        while (added < MaxAddsPerFrame && _readyScenes.Count > 0)
        {
            (Vector2I coord, PackedScene scene) = _readyScenes[0];
            _readyScenes.RemoveAt(0);
            if (Distance(coord, centre) > UnloadRadius) continue;
            Place(coord, scene);
            added++;
        }
    }

    void Place(Vector2I coord, PackedScene scene)
    {
        Node chunk = scene.Instantiate();
        if (chunk is Node3D chunk3D) chunk3D.Position = new Vector3(coord.X * ChunkSize, 0, coord.Y * ChunkSize);
        AddChild(chunk);
        Loaded[coord] = chunk;
        EmitSignal(SignalName.ChunkLoaded, coord, chunk);
    }

    void Unload(Vector2I centre)
    {
        foreach (Vector2I coord in new List<Vector2I>(Loaded.Keys))
        {
            if (Distance(coord, centre) <= UnloadRadius) continue;
            if (IsInstanceValid(Loaded[coord])) Loaded[coord].QueueFree();
            Loaded.Remove(coord);
            EmitSignal(SignalName.ChunkUnloaded, coord);
        }
    }

    // A chunk freed by other code (a destructible chunk, a level script) is forgotten, so it loads again while in range.
    void ForgetFreed()
    {
        foreach (Vector2I coord in new List<Vector2I>(Loaded.Keys))
        {
            if (IsInstanceValid(Loaded[coord])) continue;
            Loaded.Remove(coord);
            EmitSignal(SignalName.ChunkUnloaded, coord);
        }
    }

    void ShiftOrigin(Node3D target)
    {
        if (OriginShiftDistance <= 0) return;
        Vector3 at = target.GlobalPosition;
        if (new Vector2(at.X, at.Z).Length() <= OriginShiftDistance) return;
        var shift = new Vector3(Mathf.Snapped(at.X, ChunkSize), 0, Mathf.Snapped(at.Z, ChunkSize));
        OriginOffset += shift;
        // Each node moves once: this node (and with it the chunks), the target and the floating_origin group, less any
        // under another of them (the camera under the player moves with the player).
        var movers = new List<Node3D> { this };
        if (!movers.Contains(target)) movers.Add(target);
        foreach (Node node in GetTree().GetNodesInGroup(FloatingOrigin))
        {
            if (node is Node3D node3D && !movers.Contains(node3D)) movers.Add(node3D);
        }
        foreach (Node3D node in movers)
        {
            if (!movers.Exists(other => other != node && other.IsAncestorOf(node))) node.GlobalPosition -= shift;
        }
        EmitSignal(SignalName.OriginShifted, shift);
    }

    public static int Distance(Vector2I a, Vector2I b) => Math.Max(Math.Abs(a.X - b.X), Math.Abs(a.Y - b.Y));
}
