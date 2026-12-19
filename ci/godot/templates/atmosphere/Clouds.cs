// The cloud layer (#411), the C# twin of clouds.gd: put one in the scene. It sets the clouds global uniform that
// clouds_sky.gdshader and cloud_shadow.gdshader read, and computes the same cover on the CPU. It needs the Wind autoload
// (Wind.cs): the layer drifts with the wind. .agents/skills/lighting/atmosphere.md.
#nullable enable
using Godot;

public partial class Clouds : Node
{
    /// <summary>0 clear sky to 1 overcast.</summary>
    [Export(PropertyHint.Range, "0,1")] public float Coverage { get; set; } = 0.45f;
    /// <summary>The size of a cloud, metres.</summary>
    [Export(PropertyHint.Range, "10,10000")] public float CloudSize { get; set; } = 600.0f;
    /// <summary>The layer's height, metres.</summary>
    [Export(PropertyHint.Range, "10,20000")] public float Height { get; set; } = 1500.0f;
    /// <summary>The softness of the edges: 0.05 crisp to 0.5 hazy.</summary>
    [Export(PropertyHint.Range, "0.01,1")] public float Softness { get; set; } = 0.15f;
    /// <summary>The sky's ShaderMaterial (clouds_sky.gdshader), to touch every frame so reflections and sky light follow
    /// the clouds: Godot redraws a sky's radiance when its material changes, not when a global uniform does (a radiance
    /// update a frame). Null, reflections keep the clouds they had until the camera moves.</summary>
    [Export] public ShaderMaterial? SkyMaterial { get; set; }

    /// <summary>Whether the clouds global is declared: once per run, since it outlives the node and adding it again (the
    /// next level's Clouds) is an engine error.</summary>
    public static bool Declared { get; private set; }

    public override void _EnterTree()
    {
        // Added with the values to start from: setting a global in the frame it is added fails.
        if (!Declared && !ProjectSettings.HasSetting("shader_globals/clouds"))
            RenderingServer.GlobalShaderParameterAdd("clouds", RenderingServer.GlobalShaderParameterType.Vec4, new Vector4(Coverage, CloudSize, Height, Softness));
        Declared = true;
    }

    public override void _Process(double delta) => Publish();

    /// <summary>Sends the layer to the shaders now (it is done every frame).</summary>
    public void Publish()
    {
        RenderingServer.GlobalShaderParameterSet("clouds", new Vector4(Coverage, CloudSize, Height, Softness));
        SkyMaterial?.SetShaderParameter("refresh", (float)(Engine.GetProcessFrames() % 4096));
    }

    // cloud_hash in the shader, in float32 as the GPU computes it.
    static float Hash(Vector2 p)
    {
        Vector3 p3 = new Vector3(p.X, p.Y, p.X) * 0.1031f;
        p3 -= p3.Floor();
        float d = p3.Dot(new Vector3(p3.Y, p3.Z, p3.X) + new Vector3(33.33f, 33.33f, 33.33f));
        p3 += new Vector3(d, d, d);
        float h = (p3.X + p3.Y) * p3.Z;
        return h - Mathf.Floor(h);
    }

    static float Noise(Vector2 p)
    {
        Vector2 i = p.Floor();
        Vector2 f = p - i;
        Vector2 u = f * f * (new Vector2(3.0f, 3.0f) - 2.0f * f);
        float a = Hash(i);
        float b = Hash(i + new Vector2(1.0f, 0.0f));
        float c = Hash(i + new Vector2(0.0f, 1.0f));
        float d = Hash(i + new Vector2(1.0f, 1.0f));
        return Mathf.Lerp(Mathf.Lerp(a, b, u.X), Mathf.Lerp(c, d, u.X), u.Y);
    }

    static float Fbm(Vector2 p)
    {
        float total = 0.0f;
        float amplitude = 0.5f;
        for (int octave = 0; octave < 4; octave++)
        {
            total += amplitude * Noise(p);
            p = p * 2.03f + new Vector2(17.1f, 9.2f);
            amplitude *= 0.5f;
        }
        return total / 0.9375f;
    }

    /// <summary>The cover at a point of the layer (world x, z) at the wind's time: 0 clear sky to 1 thick cloud (cloud_cover).</summary>
    public float CoverAt(Vector2 xz, Wind wind)
    {
        Vector2 drift = wind.Direction() * wind.Strength * wind.Time;
        float n = Fbm((xz - drift) / Mathf.Max(CloudSize, 0.001f));
        float threshold = 1.0f - Coverage;
        return Mathf.SmoothStep(threshold - Softness * 0.5f, threshold + Softness * 0.5f, n);
    }

    /// <summary>
    /// How much sunlight reaches a world point through the layer: 1 in the open, 1 - shadow under thick cloud
    /// (cloud_light). toSun is the direction toward the sun, unit length.
    /// </summary>
    public float LightAt(Vector3 worldPos, Vector3 toSun, float shadow, Wind wind)
    {
        if (toSun.Y <= 0.001f || worldPos.Y >= Height) return 1.0f;
        Vector2 xz = new Vector2(worldPos.X, worldPos.Z) + new Vector2(toSun.X, toSun.Z) * ((Height - worldPos.Y) / toSun.Y);
        return 1.0f - shadow * CoverAt(xz, wind);
    }
}
