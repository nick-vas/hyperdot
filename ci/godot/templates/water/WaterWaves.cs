// The water's waves on the CPU (#412), the C# twin of water_waves.gd: the same Gerstner sum as water_waves.gdshaderinc,
// so buoyancy and "is the camera under water" agree with the picture. It sets the material's wave_time every frame and
// reads the waves from it, so the two cannot drift. .agents/skills/godot-shaders-vfx/water.md.
using System.Collections.Generic;
using Godot;

[GlobalClass]
public partial class WaterWaves : Node
{
    public const float Gravity = 9.81f;
    static readonly StringName[] WaveParameters = { "wave_a", "wave_b", "wave_c" };
    static readonly StringName WaveTime = "wave_time";

    /// <summary>The water's ShaderMaterial (water.gdshader, or any shader including water_waves.gdshaderinc).</summary>
    [Export] public ShaderMaterial Material { get; set; }

    /// <summary>The height of the water at rest (the water mesh's y).</summary>
    [Export] public float Level { get; set; }

    /// <summary>Seconds since the water started; a double here, a 32-bit float on the GPU (see water.md on long sessions).</summary>
    public double Time { get; set; }

    public List<Vector4> Waves { get; } = new();

    public override void _Ready() => Refresh();

    /// <summary>Reads the waves from the material again: call it after changing them.</summary>
    public void Refresh()
    {
        Waves.Clear();
        foreach (StringName parameter in WaveParameters)
        {
            // A uniform left at its default reads null: the shader's defaults, which must match these.
            Variant wave = Material?.GetShaderParameter(parameter) ?? default;
            Waves.Add(wave.VariantType == Variant.Type.Vector4 ? wave.AsVector4() : DefaultWave(parameter));
        }
    }

    public override void _Process(double delta)
    {
        Time += delta;
        Material?.SetShaderParameter(WaveTime, (float)Time);
    }

    /// <summary>The water's height at world point (x, z) now.</summary>
    public float HeightAt(float x, float z) => Level + Height(Waves, new Vector2(x, z), (float)Time);

    /// <summary>True when point is below the surface (the camera's position: switch the underwater fog and tint on this).</summary>
    public bool IsUnder(Vector3 point) => point.Y < HeightAt(point.X, point.Z);

    public static Vector4 DefaultWave(StringName parameter) => parameter.ToString() switch
    {
        "wave_a" => new Vector4(1.0f, 0.0f, 0.25f, 8.0f),
        "wave_b" => new Vector4(0.6f, 0.8f, 0.2f, 5.0f),
        _ => new Vector4(-0.4f, 0.9f, 0.15f, 3.0f),
    };

    /// <summary>How far the surface point that rests at p (world x, z) has moved at time t.</summary>
    public static Vector3 Displacement(IReadOnlyList<Vector4> waves, Vector2 p, float t)
    {
        Vector3 offset = Vector3.Zero;
        foreach (Vector4 wave in waves)
        {
            float k = Mathf.Tau / wave.W;
            Vector2 d = new Vector2(wave.X, wave.Y).Normalized();
            float f = k * (d.Dot(p) - Mathf.Sqrt(Gravity / k) * t);
            float a = wave.Z / k;
            offset += new Vector3(d.X * a * Mathf.Cos(f), a * Mathf.Sin(f), d.Y * a * Mathf.Cos(f));
        }
        return offset;
    }

    /// <summary>
    /// The height above the rest level at world point p (x, z). Gerstner waves move points sideways too, so the point over
    /// p rested somewhere else: find it (each step multiplies the error by at most the steepnesses' sum, 0.6 by default),
    /// then take its height. Displacement(p).Y would be the height of a neighbour.
    /// </summary>
    public static float Height(IReadOnlyList<Vector4> waves, Vector2 p, float t)
    {
        Vector2 rest = p;
        for (int i = 0; i < 8; i++)
        {
            Vector3 moved = Displacement(waves, rest, t);
            rest = p - new Vector2(moved.X, moved.Z);
        }
        return Displacement(waves, rest, t).Y;
    }
}
