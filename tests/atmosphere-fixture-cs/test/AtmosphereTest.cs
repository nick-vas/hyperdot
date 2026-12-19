#nullable enable
namespace AtmosphereCs.Tests;

using System.Threading.Tasks;
using GdUnit4;
using Godot;
using static GdUnit4.Assertions;

// The C# twins of the atmosphere templates, against the numbers the GDScript twins give at the same points
// (tests/atmosphere/atmosphere.gd's "cpu", checked by tests/Test-Atmosphere.ps1): the wind 60 degrees, 6 m/s with gusts of
// 4, at 37.25 s; the layer at coverage 0.45, 600 m clouds, 1500 m up, softness 0.15.
[TestSuite]
[RequireGodotRuntime]
public class AtmosphereTest
{
    static readonly Vector3[] Points = { new(0, 0, 0), new(120, 0, -45), new(-333, 5, 250) };
    // velocity x, velocity z, gust, cover, light through the layer toward (0.3, 0.8, 0.2) with shadow 0.6
    static readonly float[][] Expected =
    {
        new[] { 5.328f, -3.0761f, 0.0381f, 0.0f, 0.8433f },
        new[] { 6.9894f, -4.0353f, 0.5177f, 0.0f, 1.0f },
        new[] { 7.0309f, -4.0593f, 0.5296f, 0.5314f, 0.4f },
    };

    static Wind MakeWind() => new() { DirectionDegrees = 60.0f, Strength = 6.0f, GustStrength = 4.0f, Time = 37.25f };

    static Clouds MakeClouds() => new() { Coverage = 0.45f, CloudSize = 600.0f, Height = 1500.0f, Softness = 0.15f };

    [TestCase]
    public void WindMatchesTheGdscriptTwin()
    {
        Wind wind = MakeWind();
        AssertThat(wind.Direction().IsEqualApprox(new Vector2(0.866025f, -0.5f))).IsTrue();
        for (int i = 0; i < Points.Length; i++)
        {
            Vector3 v = wind.VelocityAt(Points[i], wind.Time);
            AssertFloat(v.X).IsEqualApprox(Expected[i][0], 0.002f);
            AssertFloat(v.Z).IsEqualApprox(Expected[i][1], 0.002f);
            AssertFloat(v.Y).IsEqual(0.0f);
            AssertFloat(wind.GustAt(Points[i], wind.Time)).IsEqualApprox(Expected[i][2], 0.001f);
        }
        wind.Free();
    }

    [TestCase]
    public void CloudsMatchTheGdscriptTwin()
    {
        Wind wind = MakeWind();
        Clouds clouds = MakeClouds();
        Vector3 toSun = new Vector3(0.3f, 0.8f, 0.2f).Normalized();
        for (int i = 0; i < Points.Length; i++)
        {
            AssertFloat(clouds.CoverAt(new Vector2(Points[i].X, Points[i].Z), wind)).IsEqualApprox(Expected[i][3], 0.002f);
            AssertFloat(clouds.LightAt(Points[i], toSun, 0.6f, wind)).IsEqualApprox(Expected[i][4], 0.002f);
        }
        // Above the layer, or with the sun down, nothing shades.
        AssertFloat(clouds.LightAt(new Vector3(0, 2000, 0), toSun, 0.6f, wind)).IsEqual(1.0f);
        AssertFloat(clouds.LightAt(Points[2], new Vector3(0, -1, 0), 0.6f, wind)).IsEqual(1.0f);
        clouds.Free();
        wind.Free();
    }

    [TestCase]
    public void ParticlesLeanWithTheWind()
    {
        Wind wind = MakeWind();
        var particles = new GpuParticles3D { ProcessMaterial = new ParticleProcessMaterial(), Position = Points[1] };
        wind.BlowParticles(particles, 0.5f);
        Vector3 gravity = ((ParticleProcessMaterial)particles.ProcessMaterial).Gravity;
        AssertFloat(gravity.X).IsEqualApprox(Expected[1][0] * 0.5f, 0.002f);
        AssertFloat(gravity.Z).IsEqualApprox(Expected[1][1] * 0.5f, 0.002f);
        AssertFloat(gravity.Y).IsEqualApprox(-9.8f, 0.001f);
        particles.Free();
        wind.Free();
    }

    [TestCase]
    public async Task EnteringTheTreeDeclaresTheGlobalsOnce()
    {
        var tree = (SceneTree)Engine.GetMainLoop();
        Wind wind = MakeWind();
        Clouds clouds = MakeClouds();
        tree.Root.AddChild(wind);
        tree.Root.AddChild(clouds);
        AssertThat(Wind.Declared).IsTrue();
        AssertThat(Clouds.Declared).IsTrue();
        await tree.ToSignal(tree, SceneTree.SignalName.ProcessFrame);
        await tree.ToSignal(tree, SceneTree.SignalName.ProcessFrame);
        // _Process publishes and the wind's time runs on, as wind.gd's does.
        AssertFloat(wind.Time).IsGreater(37.25f);
        // The next level's Wind and Clouds: the globals outlive the first ones and are not added again.
        wind.QueueFree();
        clouds.QueueFree();
        Wind windAgain = MakeWind();
        Clouds cloudsAgain = MakeClouds();
        tree.Root.AddChild(windAgain);
        tree.Root.AddChild(cloudsAgain);
        await tree.ToSignal(tree, SceneTree.SignalName.ProcessFrame);
        AssertThat(Wind.Declared && Clouds.Declared).IsTrue();
        windAgain.QueueFree();
        cloudsAgain.QueueFree();
    }
}