// One wind for the whole game (#411), the C# twin of wind.gd: add it as an autoload named Wind (Project Settings >
// Globals; use this or wind.gd, not both). It sets the global shader uniforms of wind.gdshaderinc every frame, so foliage,
// water and cloud shaders read the same wind, and computes the same velocity on the CPU for particles and physics.
// .agents/skills/lighting/atmosphere.md; tests/Test-Atmosphere.ps1 measures the GDScript twin, tests/Test-AtmosphereCs.ps1
// this one.
//
//   GetNode<Wind>("/root/Wind").DirectionDegrees = 90.0f;   // blowing toward +X
#nullable enable
using Godot;

public partial class Wind : Node
{
    /// <summary>WIND_GUST_LENGTH in wind.gdshaderinc.</summary>
    public const float GustLength = 24.0f;

    /// <summary>The direction it blows toward, in degrees on the ground: 0 toward -Z, 90 toward +X.</summary>
    [Export(PropertyHint.Range, "0,360")] public float DirectionDegrees { get; set; }
    /// <summary>The steady speed, metres a second (a breeze 3, a strong wind 12, a gale 20).</summary>
    [Export(PropertyHint.Range, "0,60")] public float Strength { get; set; } = 3.0f;
    /// <summary>The gusts' extra speed on top, metres a second.</summary>
    [Export(PropertyHint.Range, "0,60")] public float GustStrength { get; set; } = 2.0f;
    /// <summary>Seconds since the wind started; the shaders read the same.</summary>
    public float Time { get => (float)_time; set => _time = value; }
    // Counted in double as wind.gd does: a float sum loses whole steps after a few hours.
    double _time;

    /// <summary>Whether the wind globals are declared: once per run, since they outlive the node and adding them again
    /// is an engine error.</summary>
    public static bool Declared { get; private set; }

    public override void _EnterTree()
    {
        // Declared here when project.godot does not, before the first scene loads its shaders, with the values to start
        // from: setting a global in the frame it is added fails. (RenderingServer's own list of globals is for the editor.)
        if (Declared)
            return;
        Declared = true;
        Vector2 dir = Direction();
        if (!ProjectSettings.HasSetting("shader_globals/wind"))
            RenderingServer.GlobalShaderParameterAdd("wind", RenderingServer.GlobalShaderParameterType.Vec4, new Vector4(dir.X, dir.Y, Strength, GustStrength));
        if (!ProjectSettings.HasSetting("shader_globals/wind_time"))
            RenderingServer.GlobalShaderParameterAdd("wind_time", RenderingServer.GlobalShaderParameterType.Float, Time);
    }

    public override void _Process(double delta)
    {
        _time += delta;
        Publish();
    }

    /// <summary>Sends the wind to the shaders now (it is done every frame).</summary>
    public void Publish()
    {
        Vector2 dir = Direction();
        RenderingServer.GlobalShaderParameterSet("wind", new Vector4(dir.X, dir.Y, Strength, GustStrength));
        RenderingServer.GlobalShaderParameterSet("wind_time", Time);
    }

    /// <summary>The direction it blows toward on the ground, as (world x, world z), unit length.</summary>
    public Vector2 Direction()
    {
        float angle = Mathf.DegToRad(DirectionDegrees);
        return new Vector2(Mathf.Sin(angle), -Mathf.Cos(angle));
    }

    /// <summary>How much of the gusts' speed blows at a world position at time t: 0 to 1 (wind_gust in the shader).</summary>
    public float GustAt(Vector3 worldPos, float t)
    {
        Vector2 dir = Direction();
        float along = worldPos.X * dir.X + worldPos.Z * dir.Y;
        float across = -worldPos.X * dir.Y + worldPos.Z * dir.X;
        float phase = (along - t * Mathf.Max(Strength, 1.0f)) * (Mathf.Tau / GustLength) + 0.8f * Mathf.Sin(across * 0.13f);
        return 0.5f + 0.5f * Mathf.Sin(phase);
    }

    /// <summary>The wind's velocity at a world position at time t, metres a second (wind_at in the shader).</summary>
    public Vector3 VelocityAt(Vector3 worldPos, float t)
    {
        Vector2 dir = Direction();
        float speed = Strength + GustStrength * GustAt(worldPos, t);
        return new Vector3(dir.X, 0.0f, dir.Y) * speed;
    }

    /// <summary>
    /// Leans GPU particles with the wind: their ParticleProcessMaterial's gravity becomes Godot's gravity plus the wind at
    /// the emitter times drag (0.1 for rain, 0.5 for snow or dust, 1 for smoke). Call it when the wind changes, or each
    /// frame for gusts.
    /// </summary>
    public void BlowParticles(GpuParticles3D particles, float drag)
    {
        if (particles.ProcessMaterial is not ParticleProcessMaterial material) return;
        Vector3 down = (float)ProjectSettings.GetSetting("physics/3d/default_gravity") * Vector3.Down;
        material.Gravity = down + VelocityAt(particles.IsInsideTree() ? particles.GlobalPosition : particles.Position, Time) * drag;
    }
}
