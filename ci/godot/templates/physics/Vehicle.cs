// A VehicleBody3D that stays on its wheels (#416), the C# twin of vehicle.gd. Add VehicleWheel3D children (front ones
// UseAsSteering, driven ones UseAsTraction) and a CollisionShape3D; +Z is forward. Set Throttle, Steer and Braking from
// input each frame. It gives every wheel SuspensionStiffness = Stiffness (Godot's 5.88 lets the body rest on the ground)
// and WheelRollInfluence = RollInfluence, and a SuspensionMaxForce of at least four times its share of the weight (Godot's
// 6,000 N a wheel cannot lift a car over about 2,400 kg), all on the wheels it has on ready; for stronger gravity raise
// Stiffness in proportion. It eases the steering in and narrows it with speed (the test car's
// front wheels turned 0.3 radians at 20 m/s put it on its roof), and puts a car that has been on its side or roof for
// RightingTime seconds back on its wheels. A centre of mass 0.3 m lower kept the car on its wheels in that turn, but made
// it lean more in a gentle one. .agents/skills/physics/SKILL.md.
#nullable enable
using System.Linq;
using Godot;

[GlobalClass]
public partial class Vehicle : VehicleBody3D
{
    /// <summary>Put back on its wheels.</summary>
    [Signal] public delegate void RightedEventHandler();

    /// <summary>Forward push in metres a second squared at full throttle (EngineForce = Mass * Acceleration).</summary>
    [Export] public float Acceleration { get; set; } = 6.0f;
    /// <summary>No push above this speed, metres a second.</summary>
    [Export] public float TopSpeed { get; set; } = 20.0f;
    /// <summary>Brake force per kilogram at full braking (Godot suggests 25 to 30 for a 1,000 kg car braking hard).</summary>
    [Export] public float BrakeStrength { get; set; } = 0.03f;
    /// <summary>Wheel angle at full lock, radians.</summary>
    [Export] public float MaxSteer { get; set; } = 0.45f;
    /// <summary>Radians a second the wheels turn towards the input.</summary>
    [Export] public float SteerSpeed { get; set; } = 2.0f;
    /// <summary>Share of MaxSteer left at TopSpeed.</summary>
    [Export] public float SteerAtSpeed { get; set; } = 0.4f;
    /// <summary>Given to every wheel's SuspensionStiffness on ready.</summary>
    [Export] public float Stiffness { get; set; } = 40.0f;
    /// <summary>Given to every wheel's WheelRollInfluence on ready.</summary>
    [Export] public float RollInfluence { get; set; } = 0.1f;
    /// <summary>Seconds upside down or on its side before it is righted; 0 or less never.</summary>
    [Export] public float RightingTime { get; set; } = 2.0f;

    /// <summary>-1 to 1: reverse to full throttle.</summary>
    public float Throttle { get; set; }
    /// <summary>-1 to 1: right to left.</summary>
    public float Steer { get; set; }
    /// <summary>0 to 1.</summary>
    public float Braking { get; set; }

    float _upset;

    public override void _Ready()
    {
        var wheels = GetChildren().OfType<VehicleWheel3D>().ToList();
        float weight = Mass * GravityScale * ProjectSettings.GetSetting("physics/3d/default_gravity").AsSingle();
        foreach (var wheel in wheels)
        {
            wheel.SuspensionStiffness = Stiffness;
            wheel.WheelRollInfluence = RollInfluence;
            wheel.SuspensionMaxForce = Mathf.Max(wheel.SuspensionMaxForce, 4.0f * weight / wheels.Count);
        }
    }

    public override void _PhysicsProcess(double delta)
    {
        float speed = LinearVelocity.Length();
        float reach = MaxSteer * Mathf.Lerp(1.0f, SteerAtSpeed, Mathf.Clamp(speed / TopSpeed, 0.0f, 1.0f));
        Steering = Mathf.MoveToward(Steering, Mathf.Clamp(Steer, -1.0f, 1.0f) * reach, SteerSpeed * (float)delta);
        EngineForce = speed < TopSpeed ? Mathf.Clamp(Throttle, -1.0f, 1.0f) * Acceleration * Mass : 0.0f;
        Brake = Mathf.Clamp(Braking, 0.0f, 1.0f) * BrakeStrength * Mass;
        if (RightingTime <= 0.0f) return;
        if (GlobalBasis.Y.Y < 0.3f && speed < 1.0f)
        {
            _upset += (float)delta;
            if (_upset >= RightingTime) Right();
        }
        else
        {
            _upset = 0.0f;
        }
    }

    /// <summary>Back on its wheels where it is, facing where it faced, a metre up, still.</summary>
    public void Right()
    {
        var forward = GlobalBasis.Z;
        forward.Y = 0.0f;
        if (forward.Length() < 0.01f) forward = Vector3.Back;
        GlobalTransform = new Transform3D(Basis.LookingAt(-forward.Normalized()), GlobalPosition + Vector3.Up);
        LinearVelocity = Vector3.Zero;
        AngularVelocity = Vector3.Zero;
        _upset = 0.0f;
        EmitSignal(SignalName.Righted);
    }
}
