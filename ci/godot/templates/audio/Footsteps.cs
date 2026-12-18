// Footsteps that follow the ground (#417), the C# twin of footsteps.gd: every Stride metres walked, a ray down finds what
// is underfoot and the sound for that surface plays. Put it at the character's feet (a child of the character, at the
// soles) with an AudioStreamPlayer3D. .agents/skills/game-audio/space.md.
//
// The surface comes from, in order: a "surface" metadata on the collider; for a GridMap, the name of the cell's item in its
// MeshLibrary; the first of the collider's groups that Sounds has; its PhysicsMaterialOverride's ResourceName; otherwise
// "default". SurfaceOf is static, so impact effects (bullet holes, sparks, dust) use the same table.
#nullable enable
using System.Collections.Generic;
using Godot;

[GlobalClass]
public partial class Footsteps : Node3D
{
    [Signal] public delegate void SteppedEventHandler(StringName surface);

    static readonly StringName SurfaceMeta = "surface";
    static readonly StringName Default = "default";

    /// <summary>The player the steps play on.</summary>
    [Export] public AudioStreamPlayer3D? Player { get; set; }

    /// <summary>One stream per surface, an AudioStreamRandomizer for variation; "default" for anything else.</summary>
    [Export] public Godot.Collections.Dictionary<StringName, AudioStream> Sounds { get; set; } = new();

    /// <summary>Metres between steps: the character's stride (about 0.7 walking, 1.2 running); 0 or less for none (steps only from Step()).</summary>
    [Export] public float Stride { get; set; } = 0.7f;

    /// <summary>How far down the ray looks. Off the ground (a jump, a ledge) it finds nothing and no step plays.</summary>
    [Export] public float RayLength { get; set; } = 0.6f;

    [Export(PropertyHint.Layers3DPhysics)] public uint CollisionMask { get; set; } = 1;

    public StringName LastSurface { get; private set; } = "";

    float _travelled;
    Vector3 _last;

    public override void _Ready() => _last = GlobalPosition;

    public override void _PhysicsProcess(double delta)
    {
        Vector3 now = GlobalPosition;
        float moved = new Vector2(now.X - _last.X, now.Z - _last.Z).Length();
        _last = now;
        if (Stride <= 0)
        {
            _travelled = 0;
            return;
        }
        _travelled += moved;
        if (_travelled >= Stride)
        {
            _travelled %= Stride;
            Step();
        }
    }

    /// <summary>
    /// Plays the step for what is underfoot now (call it from an animation's foot-down event instead of the stride, if the
    /// character is animated). Returns the surface, or "" when nothing is underfoot.
    /// </summary>
    public StringName Step()
    {
        StringName surface = SurfaceBelow();
        if (surface == "") return surface;
        LastSurface = surface;
        AudioStream? stream = Sounds.TryGetValue(surface, out AudioStream? found) ? found : Sounds.GetValueOrDefault(Default);
        if (Player != null && stream != null)
        {
            Player.Stream = stream;
            Player.Play();
        }
        EmitSignal(SignalName.Stepped, surface);
        return surface;
    }

    public StringName SurfaceBelow()
    {
        Vector3 from = GlobalPosition + Vector3.Up * 0.1f;
        var query = PhysicsRayQueryParameters3D.Create(from, GlobalPosition + Vector3.Down * RayLength, CollisionMask);
        if (GetParent() is CollisionObject3D body) query.Exclude = new Godot.Collections.Array<Rid> { body.GetRid() };
        Godot.Collections.Dictionary hit = GetWorld3D().DirectSpaceState.IntersectRay(query);
        // A collider freed this frame comes back null: no step rather than a default one.
        GodotObject? collider = hit.Count == 0 ? null : hit["collider"].AsGodotObject();
        if (collider == null) return "";
        return SurfaceOf(collider, hit["position"].AsVector3(), Sounds.Keys);
    }

    /// <summary>The surface of collider at point (world), among known; "default" when nothing names one.</summary>
    public static StringName SurfaceOf(GodotObject? collider, Vector3 point, ICollection<StringName> known)
    {
        if (collider == null) return Default;
        if (collider.HasMeta(SurfaceMeta)) return collider.GetMeta(SurfaceMeta).AsStringName();
        if (collider is GridMap grid && grid.MeshLibrary != null)
        {
            // The point is on the cell's top face: a little below it is inside the cell.
            int item = grid.GetCellItem(grid.LocalToMap(grid.ToLocal(point + Vector3.Down * 0.01f)));
            if (item != GridMap.InvalidCellItem)
            {
                StringName itemName = grid.MeshLibrary.GetItemName(item);
                if (known.Contains(itemName)) return itemName;
            }
        }
        if (collider is Node node)
        {
            foreach (StringName group in node.GetGroups())
            {
                if (known.Contains(group)) return group;
            }
        }
        // StaticBody3D and RigidBody3D have one.
        if (collider.Get("physics_material_override").AsGodotObject() is PhysicsMaterial material)
        {
            StringName materialName = material.ResourceName;
            if (known.Contains(materialName)) return materialName;
        }
        return Default;
    }
}
