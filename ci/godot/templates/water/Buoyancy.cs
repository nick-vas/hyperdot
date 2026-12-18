// Floats a RigidBody3D on WaterWaves (#412), the C# twin of buoyancy.gd: each point below the surface pushes up in
// proportion to how deep it is, so the body settles with its points FloatDepth under the water and rocks with the waves,
// and the water drags at it. Add it as a child of the body, and lower the body's centre of mass as a hull's ballast does
// (CenterOfMassMode Custom, about a third of its height below its middle): without it a box with its points at the bottom
// rolls over in waves, at any drag (tests/Test-Water.ps1). .agents/skills/godot-shaders-vfx/water.md.
using Godot;

[GlobalClass]
public partial class Buoyancy : Node
{
    [Export] public WaterWaves Waves { get; set; }

    /// <summary>Points on the body, in its local space: its bottom corners, or a few along a hull's keel.</summary>
    [Export] public Vector3[] Points { get; set; } =
    {
        new(-0.5f, -0.5f, -0.5f), new(0.5f, -0.5f, -0.5f), new(-0.5f, -0.5f, 0.5f), new(0.5f, -0.5f, 0.5f),
    };

    /// <summary>
    /// How deep the points sit in calm water. The body stays upright while the points' mean squared distance from its
    /// centre across the tilt over FloatDepth exceeds how far they sit below its centre of mass (buoyancy.gd).
    /// </summary>
    [Export] public float FloatDepth { get; set; } = 0.25f;

    /// <summary>The depth past which a point pushes no harder: the body's height.</summary>
    [Export] public float MaxDepth { get; set; } = 1.0f;

    /// <summary>The body's linear and angular damping when every point is under (scaled by the share of points under).</summary>
    [Export] public float Drag { get; set; } = 4.0f;

    RigidBody3D _body;

    public override void _Ready() => _body = GetParent() as RigidBody3D;

    public override void _PhysicsProcess(double delta)
    {
        if (_body == null || Waves == null || Points.Length == 0) return;
        float gravity = _body.GetGravity().Length() * _body.GravityScale;
        float perPoint = _body.Mass * gravity / Points.Length / FloatDepth;
        int under = 0;
        foreach (Vector3 point in Points)
        {
            Vector3 world = _body.GlobalTransform * point;
            float depth = Waves.HeightAt(world.X, world.Z) - world.Y;
            if (depth > 0)
            {
                under++;
                // Capped, so a body thrown deep comes up without being shot out of the water.
                _body.ApplyForce(Vector3.Up * perPoint * Mathf.Min(depth, MaxDepth), world - _body.GlobalPosition);
            }
        }
        // Godot's damping, not a force against the velocity: it is integrated stably at any physics rate.
        float share = (float)under / Points.Length;
        _body.LinearDamp = Drag * share;
        _body.AngularDamp = Drag * share;
    }
}
