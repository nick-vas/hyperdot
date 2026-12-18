#nullable enable
namespace WaterCs.Tests;

using System.Collections.Generic;
using System.Threading.Tasks;
using GdUnit4;
using Godot;
using static GdUnit4.Assertions;

// The C# twins of the water's CPU waves and buoyancy: the same heights as the GDScript twin at tests/water/points.json's
// points, the rest point found for every point of a grid, the shader's defaults, the waves read from the material,
// wave_time driven from the CPU, and Buoyancy floating a ballasted box.
[TestSuite]
[RequireGodotRuntime]
public class WaterWavesTest
{
    static SceneTree Tree => (SceneTree)Engine.GetMainLoop();

    static readonly string[] Parameters = { "wave_a", "wave_b", "wave_c" };

    static List<Vector4> Defaults()
    {
        var waves = new List<Vector4>();
        foreach (string parameter in Parameters) waves.Add(WaterWaves.DefaultWave(parameter));
        return waves;
    }

    [TestCase]
    public void HeightsMatchTheGdscriptTwin()
    {
        var file = Json.ParseString(FileAccess.GetFileAsString("res://test/points.json")).AsGodotDictionary();
        var points = file["points"].AsGodotArray();
        AssertThat(points.Count).IsEqual(4);
        foreach (Variant entry in points)
        {
            var point = entry.AsGodotDictionary();
            float height = WaterWaves.Height(Defaults(), new Vector2((float)point["x"].AsDouble(), (float)point["z"].AsDouble()), (float)point["t"].AsDouble());
            AssertThat(Mathf.Abs(height - (float)point["height"].AsDouble())).IsLess(0.0001f);
        }
    }

    [TestCase]
    public void TheRestPointLandsUnderThePoint()
    {
        List<Vector4> waves = Defaults();
        float worst = 0;
        for (int i = -10; i <= 10; i++)
        {
            for (int j = -10; j <= 10; j++)
            {
                var p = new Vector2(i * 1.7f, j * 1.3f);
                Vector2 rest = p;
                for (int step = 0; step < 8; step++)
                {
                    Vector3 moved = WaterWaves.Displacement(waves, rest, 3.3f);
                    rest = p - new Vector2(moved.X, moved.Z);
                }
                Vector3 landed = WaterWaves.Displacement(waves, rest, 3.3f);
                worst = Mathf.Max(worst, (rest + new Vector2(landed.X, landed.Z) - p).Length());
                AssertThat(WaterWaves.Height(waves, p, 3.3f)).IsEqual(landed.Y);
            }
        }
        AssertThat(worst).IsLess(0.001f);
    }

    [TestCase]
    public void TheDefaultsAreTheShaders()
    {
        string include = FileAccess.GetFileAsString("res://test/water_waves.gdshaderinc");
        foreach (string parameter in Parameters)
        {
            var match = new RegEx();
            match.Compile($"uniform vec4 {parameter} = vec4\\(([^)]*)\\);");
            RegExMatch found = match.Search(include);
            AssertThat(found).IsNotNull();
            string[] parts = found!.GetString(1).Split(",");
            var quoted = new Vector4(parts[0].ToFloat(), parts[1].ToFloat(), parts[2].ToFloat(), parts[3].ToFloat());
            AssertThat(WaterWaves.DefaultWave(parameter)).IsEqual(quoted);
        }
    }

    [TestCase]
    public async Task ItReadsTheMaterialAndDrivesItsTime()
    {
        var material = new ShaderMaterial { Shader = GD.Load<Shader>("res://test/water.gdshader") };
        var calm = new Vector4(1, 0, 0.05f, 10);
        material.SetShaderParameter("wave_b", calm);
        var node = new WaterWaves { Material = material, Level = 2 };
        Tree.Root.AddChild(node);
        AssertThat(node.Waves[1]).IsEqual(calm);
        AssertThat(node.Waves[0]).IsEqual(WaterWaves.DefaultWave("wave_a"));
        for (int i = 0; i < 5; i++) await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
        float time = (float)material.GetShaderParameter("wave_time").AsDouble();
        AssertThat(time).IsGreater(0f);
        AssertThat(time).IsEqual((float)node.Time);
        float surface = node.HeightAt(1, 1);
        AssertThat(Mathf.Abs(surface - 2)).IsLess(0.5f);
        AssertThat(node.IsUnder(new Vector3(1, surface - 0.05f, 1))).IsTrue();
        AssertThat(node.IsUnder(new Vector3(1, surface + 0.05f, 1))).IsFalse();
        node.QueueFree();
    }

    // Buoyancy.cs on the default waves: a 1 m box of 100 kg ballasted 0.35 m down, dropped from 2 m, rides with its centre
    // about 0.25 m over the surface after 4 s and stays within 50 degrees of upright, as buoyancy.gd does in Test-Water.ps1.
    [TestCase(Timeout = 60000)]
    public async Task BuoyancyFloatsABallastedBoxUpright()
    {
        var material = new ShaderMaterial { Shader = GD.Load<Shader>("res://test/water.gdshader") };
        var waves = new WaterWaves { Material = material };
        Tree.Root.AddChild(waves);
        var body = new RigidBody3D
        {
            Mass = 100,
            CenterOfMassMode = RigidBody3D.CenterOfMassModeEnum.Custom,
            CenterOfMass = new Vector3(0, -0.35f, 0),
            Position = new Vector3(1, 2, -2),
        };
        body.AddChild(new CollisionShape3D { Shape = new BoxShape3D() });
        body.AddChild(new Buoyancy { Waves = waves });
        Tree.Root.AddChild(body);
        double start = waves.Time;
        double gaps = 0;
        int samples = 0;
        float lowestUp = 1;
        while (waves.Time - start < 10)
        {
            await Tree.ToSignal(Tree, SceneTree.SignalName.PhysicsFrame);
            if (waves.Time - start < 4) continue;
            Vector3 at = body.GlobalPosition;
            gaps += at.Y - waves.HeightAt(at.X, at.Z);
            samples++;
            lowestUp = Mathf.Min(lowestUp, body.GlobalBasis.Y.Y);
        }
        body.QueueFree();
        waves.QueueFree();
        AssertThat(samples).IsGreater(100);
        AssertThat(Mathf.Abs(gaps / samples - 0.25)).IsLess(0.07);
        AssertThat(lowestUp).IsGreater(Mathf.Cos(Mathf.DegToRad(50)));
    }
}
