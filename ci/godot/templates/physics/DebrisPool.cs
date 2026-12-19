// Debris that cannot pile up without bound (#416), the C# twin of debris_pool.gd: Capacity RigidBody3D pieces made once
// and reused. Spawn takes a free piece, or the oldest one in use when all are taken, so a long fight never simulates more
// than Capacity bodies. A piece goes back after Lifetime seconds, shrinking over the last Shrink of them. Shatter swaps a
// whole object for its pre-cut pieces (a scene of MeshInstance3D cells from Blender's Cell Fracture, with the whole
// object's origin). Put one in the level, at the origin. .agents/skills/physics/SKILL.md.
#nullable enable
using System.Collections.Generic;
using Godot;

[GlobalClass]
public partial class DebrisPool : Node3D
{
    /// <summary>A piece went back to the pool, at the end of its life or taken for a newer one.</summary>
    [Signal] public delegate void RecycledEventHandler(RigidBody3D body);

    /// <summary>How many pieces exist at most. Measure the cost with bench -Sweep.</summary>
    [Export] public int Capacity { get; set; } = 64;

    /// <summary>Seconds a piece lives.</summary>
    [Export] public float Lifetime { get; set; } = 8.0f;

    /// <summary>Seconds at the end of its life over which a piece shrinks away instead of vanishing.</summary>
    [Export] public float Shrink { get; set; } = 0.5f;

    [Export(PropertyHint.Layers3DPhysics)] public uint CollisionLayer { get; set; } = 4;
    [Export(PropertyHint.Layers3DPhysics)] public uint CollisionMask { get; set; } = 1;

    readonly List<RigidBody3D> _bodies = new();
    readonly List<MeshInstance3D> _meshes = new();
    readonly List<CollisionShape3D> _shapes = new();
    // Seconds each piece has lived; below 0 when it is free.
    readonly List<float> _age = new();
    // The scale each piece's mesh is drawn at (the body itself is never scaled).
    readonly List<Vector3> _size = new();
    // A convex shape per mesh and scale, made once: CreateConvexShape is too slow for every hit.
    static readonly Dictionary<(Mesh, Vector3), Shape3D> Convex = new();

    public override void _Ready()
    {
        for (int i = 0; i < Capacity; i++)
        {
            var body = new RigidBody3D { Name = $"Debris{i}" };
            var mesh = new MeshInstance3D();
            var shape = new CollisionShape3D();
            body.AddChild(mesh);
            body.AddChild(shape);
            AddChild(body);
            _bodies.Add(body);
            _meshes.Add(mesh);
            _shapes.Add(shape);
            _age.Add(-1.0f);
            _size.Add(Vector3.One);
            Park(i);
        }
    }

    /// <summary>Pieces in use now.</summary>
    public int ActiveCount()
    {
        int n = 0;
        foreach (float age in _age)
            if (age >= 0.0f) n++;
        return n;
    }

    /// <summary>A piece with this mesh and shape at <paramref name="at"/> (world), moving at velocity and spinning at
    /// spin (radians a second). A scale in <paramref name="at"/> goes to the mesh, not the body (a scaled RigidBody3D is
    /// put back to scale 1 by the physics server): give a shape already at that size, as Shatter does. Takes the oldest
    /// piece in use when none is free; null when Capacity is 0.</summary>
    public RigidBody3D? Spawn(Mesh mesh, Shape3D shape, Transform3D at, Vector3 velocity = default, Vector3 spin = default, float mass = 1.0f)
    {
        if (_bodies.Count == 0) return null;
        int i = _age.IndexOf(-1.0f);
        if (i < 0)
        {
            i = Oldest();
            EmitSignal(SignalName.Recycled, _bodies[i]);
        }
        var body = _bodies[i];
        _size[i] = at.Basis.Scale;
        _meshes[i].Mesh = mesh;
        _meshes[i].Scale = _size[i];
        _shapes[i].Shape = shape;
        body.Mass = mass;
        body.GlobalTransform = new Transform3D(at.Basis.Orthonormalized(), at.Origin);
        body.CollisionLayer = CollisionLayer;
        body.CollisionMask = CollisionMask;
        body.Visible = true;
        body.Freeze = false;
        body.Sleeping = false;
        body.LinearVelocity = velocity;
        body.AngularVelocity = spin;
        _age[i] = 0.0f;
        return body;
    }

    /// <summary>Hides <paramref name="whole"/> and throws its pre-cut pieces outwards from <paramref name="from"/> (world)
    /// at speed metres a second. Returns how many it threw.</summary>
    public int Shatter(Node3D whole, PackedScene pieces, Vector3 from, float speed = 4.0f)
    {
        var cut = pieces.Instantiate();
        int thrown = 0;
        foreach (var cell in Cells(cut))
        {
            var at = whole.GlobalTransform * Relative(cell, cut);
            var outwards = at.Origin - from;
            var velocity = (outwards.Length() > 0.001f ? outwards.Normalized() : Vector3.Up) * speed;
            if (Spawn(cell.Mesh, ConvexShape(cell.Mesh, at.Basis.Scale), at, velocity) != null) thrown++;
        }
        cut.Free();
        whole.Visible = false;
        if (whole is CollisionObject3D body)
        {
            body.CollisionLayer = 0;
            body.CollisionMask = 0;
        }
        return thrown;
    }

    /// <summary>A convex shape of <paramref name="mesh"/> at <paramref name="size"/>, made once per mesh and size.</summary>
    public static Shape3D ConvexShape(Mesh mesh, Vector3 size)
    {
        var key = (mesh, size.Snapped(Vector3.One * 0.001f));
        if (Convex.TryGetValue(key, out var cached)) return cached;
        var shape = (ConvexPolygonShape3D)mesh.CreateConvexShape();
        var points = shape.Points;
        for (int p = 0; p < points.Length; p++) points[p] *= size;
        shape.Points = points;
        Convex[key] = shape;
        return shape;
    }

    public override void _PhysicsProcess(double delta)
    {
        for (int i = 0; i < _age.Count; i++)
        {
            if (_age[i] < 0.0f) continue;
            _age[i] += (float)delta;
            float left = Lifetime - _age[i];
            if (left <= 0.0f)
            {
                Park(i);
                EmitSignal(SignalName.Recycled, _bodies[i]);
            }
            else if (left < Shrink)
            {
                // Scale the mesh, never the body: a scaled RigidBody3D collides wrongly.
                _meshes[i].Scale = _size[i] * Mathf.Max(left / Shrink, 0.01f);
            }
        }
    }

    int Oldest()
    {
        int best = 0;
        for (int i = 0; i < _age.Count; i++)
            if (_age[i] > _age[best]) best = i;
        return best;
    }

    // A free piece: frozen, hidden and on no layer, so the physics server skips it.
    void Park(int i)
    {
        var body = _bodies[i];
        body.Freeze = true;
        body.Visible = false;
        body.CollisionLayer = 0;
        body.CollisionMask = 0;
        body.LinearVelocity = Vector3.Zero;
        body.AngularVelocity = Vector3.Zero;
        _age[i] = -1.0f;
    }

    static List<MeshInstance3D> Cells(Node node)
    {
        var found = new List<MeshInstance3D>();
        foreach (var child in node.GetChildren())
        {
            if (child is MeshInstance3D cell && cell.Mesh != null) found.Add(cell);
            found.AddRange(Cells(child));
        }
        return found;
    }

    // The cell's transform relative to the scene's root, without the scene being in the tree.
    static Transform3D Relative(Node3D cell, Node top)
    {
        var t = cell.Transform;
        var parent = cell.GetParent();
        while (parent != null && parent != top)
        {
            if (parent is Node3D p) t = p.Transform * t;
            parent = parent.GetParent();
        }
        return t;
    }
}
