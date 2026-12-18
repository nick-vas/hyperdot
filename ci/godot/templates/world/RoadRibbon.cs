// A road, rail bed or river as a ribbon mesh along a Curve3D (#418), the C# twin of road_ribbon.gd: two edges width apart,
// following the curve's turns and tilt, with UV v counting metres along it (a texture repeats every uvMetres) and u across
// it. .agents/skills/world/SKILL.md.
//
// For a junction, end each road short of it (startTrim and endTrim, the junction's radius) and place a junction piece (a
// scene modelled once) where the curves meet, so the roads do not cross over each other. Build at load or in a tool
// script, not per frame; give it a collider with CreateTrimeshShape() on the result.
#nullable enable
using System.Collections.Generic;
using Godot;

public static class RoadRibbon
{
    /// <summary>
    /// The ribbon along curve, from startTrim metres after its start to endTrim before its end, a cross-section every step
    /// metres (and at both ends). Empty when the trimmed curve is shorter than a step.
    /// </summary>
    public static ArrayMesh Build(Curve3D curve, float width, float step = 1.0f, float uvMetres = 4.0f, float startTrim = 0.0f, float endTrim = 0.0f)
    {
        var mesh = new ArrayMesh();
        float length = curve.GetBakedLength();
        float from = startTrim;
        float to = length - endTrim;
        if (curve.PointCount < 2 || step <= 0 || to - from < step) return mesh;
        var offsets = new List<float>();
        for (int i = 0; from + i * step < to; i++) offsets.Add(from + i * step);
        offsets.Add(to);
        var vertices = new Vector3[offsets.Count * 2];
        var normals = new Vector3[offsets.Count * 2];
        var uvs = new Vector2[offsets.Count * 2];
        for (int i = 0; i < offsets.Count; i++)
        {
            Transform3D frame = curve.SampleBakedWithRotation(offsets[i], true, true);
            Vector3 side = frame.Basis.X.Normalized() * width * 0.5f;
            Vector3 up = frame.Basis.Y.Normalized();
            vertices[i * 2] = frame.Origin - side;
            vertices[i * 2 + 1] = frame.Origin + side;
            normals[i * 2] = up;
            normals[i * 2 + 1] = up;
            float v = (offsets[i] - from) / uvMetres;
            uvs[i * 2] = new Vector2(0, v);
            uvs[i * 2 + 1] = new Vector2(1, v);
        }
        var indices = new int[(offsets.Count - 1) * 6];
        for (int i = 0; i < offsets.Count - 1; i++)
        {
            int a = i * 2;
            // Clockwise seen from above, Godot's front faces: the top is the side drawn.
            indices[i * 6] = a;
            indices[i * 6 + 1] = a + 2;
            indices[i * 6 + 2] = a + 1;
            indices[i * 6 + 3] = a + 1;
            indices[i * 6 + 4] = a + 2;
            indices[i * 6 + 5] = a + 3;
        }
        var arrays = new Godot.Collections.Array();
        arrays.Resize((int)Mesh.ArrayType.Max);
        arrays[(int)Mesh.ArrayType.Vertex] = vertices;
        arrays[(int)Mesh.ArrayType.Normal] = normals;
        arrays[(int)Mesh.ArrayType.TexUV] = uvs;
        arrays[(int)Mesh.ArrayType.Index] = indices;
        mesh.AddSurfaceFromArrays(Mesh.PrimitiveType.Triangles, arrays);
        return mesh;
    }
}
