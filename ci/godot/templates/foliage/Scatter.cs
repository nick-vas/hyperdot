// Scattering by biome rules (#413), the C# twin of scatter.gd: points no two closer than a spacing (Poisson-disc,
// Bridson's method), kept where the ground's slope, height and a noise mask allow, turned and sized from the seed, and
// grouped into one MultiMeshInstance3D per chunk. The same seed gives the same plants as scatter.gd.
// .agents/skills/procgen/SKILL.md, .agents/skills/godot-shaders-vfx/foliage.md; tests/Test-FoliageCs.ps1 holds it.
//
//   Vector2[] points = Scatter.Poisson(seed, new Rect2(-64, -64, 128, 128), 1.5);
//   var rules = new Scatter.Rules { MaxSlopeDegrees = 30, MinHeight = 0.5, MaxHeight = 40, Noise = meadow, NoiseMin = 0.1 };
//   List<Transform3D> plants = Scatter.Place(seed, points, terrain.HeightAt, rules);
//   foreach (MultiMeshInstance3D chunk in Scatter.ToMultiMeshes(plants, grassMesh, 16)) AddChild(chunk);
#nullable enable
using System;
using System.Collections.Generic;
using System.Linq;
using Godot;

public static class Scatter
{
    /// <summary>The biome rules of Place (scatter.gd's rules dictionary).</summary>
    public sealed class Rules
    {
        public double MaxSlopeDegrees { get; set; } = 90.0;
        public double MinHeight { get; set; } = double.NegativeInfinity;
        public double MaxHeight { get; set; } = double.PositiveInfinity;
        /// <summary>Keep where the noise is at least NoiseMin (-1 to 1).</summary>
        public FastNoiseLite? Noise { get; set; }
        public double NoiseMin { get; set; } = -1.0;
        public double ScaleMin { get; set; } = 0.8;
        public double ScaleMax { get; set; } = 1.2;
        /// <summary>False: plants grow up, as grass and trees do; true: rocks and debris lie along the ground.</summary>
        public bool AlignToSlope { get; set; }
    }

    /// <summary>Points in area no two closer than spacing (Bridson's Poisson-disc sampling).</summary>
    public static Vector2[] Poisson(ulong seed, Rect2 area, double spacing, int tries = 30)
    {
        var rng = new RandomNumberGenerator { Seed = seed };
        double cell = spacing / Math.Sqrt(2.0);
        int columns = Math.Max(1, (int)Math.Ceiling(area.Size.X / cell));
        int rows = Math.Max(1, (int)Math.Ceiling(area.Size.Y / cell));
        var grid = new int[columns * rows];
        Array.Fill(grid, -1);
        var points = new List<Vector2>();
        var active = new List<int>();
        double fx = area.Position.X + rng.Randf() * (double)area.Size.X;
        double fy = area.Position.Y + rng.Randf() * (double)area.Size.Y;
        var first = new Vector2((float)fx, (float)fy);
        points.Add(first);
        active.Add(0);
        grid[CellOf(first, area, cell, columns, rows)] = 0;
        while (active.Count > 0)
        {
            int pick = rng.RandiRange(0, active.Count - 1);
            Vector2 from = points[active[pick]];
            bool grown = false;
            for (int attempt = 0; attempt < tries; attempt++)
            {
                double angle = rng.Randf() * Math.Tau;
                double distance = spacing * (1.0 + rng.Randf());
                Vector2 candidate = from + new Vector2((float)Math.Cos(angle), (float)Math.Sin(angle)) * (float)distance;
                if (!area.HasPoint(candidate))
                    continue;
                if (IsFar(candidate, points, grid, area, cell, columns, rows, spacing))
                {
                    points.Add(candidate);
                    active.Add(points.Count - 1);
                    grid[CellOf(candidate, area, cell, columns, rows)] = points.Count - 1;
                    grown = true;
                    break;
                }
            }
            if (!grown)
                active.RemoveAt(pick);
        }
        return points.ToArray();
    }

    /// <summary>The points the rules keep, as transforms standing on the ground, turned about y and sized from the seed.
    /// height gives the ground's height in metres at (x, z).</summary>
    public static List<Transform3D> Place(ulong seed, IEnumerable<Vector2> points, Func<double, double, double> height, Rules rules)
    {
        var rng = new RandomNumberGenerator { Seed = seed + 1 };
        var output = new List<Transform3D>();
        foreach (Vector2 p in points)
        {
            // Draw the turn and size first, so a point's plant does not change when the rules drop another point.
            double yaw = rng.Randf() * Math.Tau;
            double size = rules.ScaleMin + rng.Randf() * (rules.ScaleMax - rules.ScaleMin);
            double y = height(p.X, p.Y);
            if (y < rules.MinHeight || y > rules.MaxHeight)
                continue;
            Vector3 normal = GroundNormal(height, p.X, p.Y);
            if (Mathf.RadToDeg(Math.Acos(Math.Clamp((double)normal.Y, -1.0, 1.0))) > rules.MaxSlopeDegrees)
                continue;
            if (rules.Noise != null && rules.Noise.GetNoise2D(p.X, p.Y) < rules.NoiseMin)
                continue;
            Basis basis = new Basis(Vector3.Up, (float)yaw).Scaled(new Vector3((float)size, (float)size, (float)size));
            if (rules.AlignToSlope)
                basis = new Basis(new Quaternion(Vector3.Up, normal)) * basis;
            output.Add(new Transform3D(basis, new Vector3(p.X, (float)y, p.Y)));
        }
        return output;
    }

    /// <summary>The ground's normal at (x, z), by central differences half a metre apart.</summary>
    public static Vector3 GroundNormal(Func<double, double, double> height, double x, double z)
    {
        const double e = 0.5;
        double dx = height(x - e, z) - height(x + e, z);
        double dz = height(x, z - e) - height(x, z + e);
        return new Vector3((float)dx, (float)(2.0 * e), (float)dz).Normalized();
    }

    /// <summary>One MultiMeshInstance3D per chunkSize square of ground (a MultiMesh is culled as one box), at the chunk's
    /// corner with its instances relative to it.</summary>
    public static List<MultiMeshInstance3D> ToMultiMeshes(IEnumerable<Transform3D> transforms, Mesh mesh, float chunkSize)
    {
        var chunks = new Dictionary<Vector2I, List<Transform3D>>();
        foreach (Transform3D t in transforms)
        {
            var key = new Vector2I(Mathf.FloorToInt(t.Origin.X / chunkSize), Mathf.FloorToInt(t.Origin.Z / chunkSize));
            if (!chunks.TryGetValue(key, out List<Transform3D>? list))
                chunks[key] = list = new List<Transform3D>();
            list.Add(t);
        }
        var output = new List<MultiMeshInstance3D>();
        foreach (Vector2I key in chunks.Keys.OrderBy(k => k.X).ThenBy(k => k.Y))
        {
            var corner = new Vector3(key.X * chunkSize, 0.0f, key.Y * chunkSize);
            List<Transform3D> list = chunks[key];
            var multimesh = new MultiMesh { TransformFormat = MultiMesh.TransformFormatEnum.Transform3D, Mesh = mesh, InstanceCount = list.Count };
            for (int i = 0; i < list.Count; i++)
                multimesh.SetInstanceTransform(i, new Transform3D(list[i].Basis, list[i].Origin - corner));
            output.Add(new MultiMeshInstance3D { Multimesh = multimesh, Position = corner, Name = $"Chunk_{key.X}_{key.Y}" });
        }
        return output;
    }

    static int CellOf(Vector2 p, Rect2 area, double cell, int columns, int rows)
    {
        int cx = Math.Clamp((int)((p.X - (double)area.Position.X) / cell), 0, columns - 1);
        int cy = Math.Clamp((int)((p.Y - (double)area.Position.Y) / cell), 0, rows - 1);
        return cy * columns + cx;
    }

    static bool IsFar(Vector2 p, List<Vector2> points, int[] grid, Rect2 area, double cell, int columns, int rows, double spacing)
    {
        int cx = (int)((p.X - (double)area.Position.X) / cell);
        int cy = (int)((p.Y - (double)area.Position.Y) / cell);
        for (int y = Math.Max(cy - 2, 0); y < Math.Min(cy + 3, rows); y++)
            for (int x = Math.Max(cx - 2, 0); x < Math.Min(cx + 3, columns); x++)
            {
                int index = grid[y * columns + x];
                if (index >= 0 && points[index].DistanceSquaredTo(p) < spacing * spacing)
                    return false;
            }
        return true;
    }
}
