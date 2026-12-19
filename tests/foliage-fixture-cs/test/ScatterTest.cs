#nullable enable
namespace FoliageCs.Tests;

using System;
using System.Collections.Generic;
using GdUnit4;
using Godot;
using static GdUnit4.Assertions;

// Scatter.cs, the C# twin of scatter.gd, against the numbers the GDScript twin gives (tests/foliage/foliage.gd's
// "scatter", checked by tests/Test-Foliage.ps1): seed 7 over a 64 m square at 1.5 m spacing; ground 0.4 x + 2 sin(0.2 z);
// slopes up to 25 degrees, heights -5 to 8 m, a noise (seed 3, frequency 0.05) at -0.2 or more; 16 m chunks.
[TestSuite]
[RequireGodotRuntime]
public class ScatterTest
{
    static readonly Rect2 Area = new(-32, -32, 64, 64);
    static readonly float[][] FirstPoints = { new[] { -4.3836f, 13.2525f }, new[] { -2.3525f, 11.7847f }, new[] { -1.2125f, 9.7794f } };
    // origin x, y, z, then basis.x's x and z (the turn and the size)
    static readonly float[][] FirstKept = { new[] { -1.2125f, 1.3685f, 9.7794f, -1.0271f, 0.4382f }, new[] { -3.2951f, -2.9875f, 20.6461f, 1.0791f, 0.4481f } };

    static double Height(double x, double z) => 0.4 * x + 2.0 * Math.Sin(z * 0.2);

    static List<Transform3D> Plants(Vector2[] points) =>
        Scatter.Place(7, points, Height, new Scatter.Rules { MaxSlopeDegrees = 25, MinHeight = -5, MaxHeight = 8, Noise = new FastNoiseLite { Seed = 3, Frequency = 0.05f }, NoiseMin = -0.2 });

    [TestCase]
    public void PoissonMatchesTheGdscriptTwin()
    {
        Vector2[] points = Scatter.Poisson(7, Area, 1.5);
        AssertInt(points.Length).IsEqual(1173);
        for (int i = 0; i < FirstPoints.Length; i++)
        {
            AssertFloat(points[i].X).IsEqualApprox(FirstPoints[i][0], 0.0002f);
            AssertFloat(points[i].Y).IsEqualApprox(FirstPoints[i][1], 0.0002f);
        }
        float closest = float.MaxValue;
        for (int i = 0; i < points.Length; i++)
            for (int j = i + 1; j < points.Length; j++)
                closest = Math.Min(closest, points[i].DistanceTo(points[j]));
        AssertFloat(closest).IsGreaterEqual(1.4999f);
        AssertThat(Scatter.Poisson(7, Area, 1.5)).IsEqual(points);
    }

    [TestCase]
    public void PlaceMatchesTheGdscriptTwin()
    {
        List<Transform3D> plants = Plants(Scatter.Poisson(7, Area, 1.5));
        AssertInt(plants.Count).IsEqual(178);
        for (int i = 0; i < FirstKept.Length; i++)
        {
            Transform3D t = plants[i];
            AssertFloat(t.Origin.X).IsEqualApprox(FirstKept[i][0], 0.0002f);
            AssertFloat(t.Origin.Y).IsEqualApprox(FirstKept[i][1], 0.0002f);
            AssertFloat(t.Origin.Z).IsEqualApprox(FirstKept[i][2], 0.0002f);
            AssertFloat(t.Basis.X.X).IsEqualApprox(FirstKept[i][3], 0.0002f);
            AssertFloat(t.Basis.X.Z).IsEqualApprox(FirstKept[i][4], 0.0002f);
        }
    }

    [TestCase]
    public void ChunksHoldEveryPlant()
    {
        List<MultiMeshInstance3D> chunks = Scatter.ToMultiMeshes(Plants(Scatter.Poisson(7, Area, 1.5)), new BoxMesh(), 16.0f);
        AssertInt(chunks.Count).IsEqual(12);
        int instances = 0;
        foreach (MultiMeshInstance3D chunk in chunks)
        {
            for (int i = 0; i < chunk.Multimesh.InstanceCount; i++)
            {
                Vector3 local = chunk.Multimesh.GetInstanceTransform(i).Origin;
                AssertBool(local.X >= -0.001f && local.X <= 16.001f && local.Z >= -0.001f && local.Z <= 16.001f).IsTrue();
            }
            instances += chunk.Multimesh.InstanceCount;
            chunk.Free();
        }
        AssertInt(instances).IsEqual(178);
    }
}
