// Impostors (#410), the C# twin of impostor.gd: a far-away model drawn as one textured quad that turns to face the camera.
// Bake renders the model once into a texture, Sprite makes the Sprite3D that shows it, and Link swaps the two by distance
// with visibility ranges. Suits round things seen from any side (trees, rocks, distant buildings): the quad shows the
// model's front from every side. .agents/skills/asset-pipeline/geometry.md; tests/Test-Geometry.ps1 measures the
// GDScript twin, tests/Test-GeometryCs.ps1 this one.
//
//   ImageTexture? texture = await Impostor.Bake(tree, this, 256, GetNode<Light3D>("Sun"));
//   if (texture != null) Impostor.Link(tree, Impostor.Sprite(texture, Impostor.Bounds(tree)), 80.0f, 4.0f);
#nullable enable
using System.Collections.Generic;
using System.Threading.Tasks;
using Godot;

public static class Impostor
{
    /// <summary>The model's box in its own space: every MeshInstance3D and MultiMeshInstance3D under it (itself included), through their transforms; lights, particles and probes are left out (a lamp's range is not its size). Needs no tree.</summary>
    public static Aabb Bounds(Node3D model)
    {
        var box = new Aabb();
        bool first = true;
        var stack = new Stack<(Node Node, Transform3D ToModel)>();
        stack.Push((model, Transform3D.Identity));
        while (stack.Count > 0)
        {
            var (node, toModel) = stack.Pop();
            if (node is MeshInstance3D or MultiMeshInstance3D && node is VisualInstance3D visual)
            {
                Aabb part = toModel * visual.GetAabb();
                box = first ? part : box.Merge(part);
                first = false;
            }
            foreach (Node child in node.GetChildren())
            {
                if (child is Node3D child3D) stack.Push((child, toModel * child3D.Transform));
            }
        }
        return box;
    }

    /// <summary>The side of the square view that holds the box from any side: the larger of its width (x or z) and its height.</summary>
    public static float ViewSize(Aabb box) => Mathf.Max(Mathf.Max(box.Size.X, box.Size.Z), box.Size.Y);

    /// <summary>
    /// Renders a copy of the model as it is now (the model itself is not touched; the copy has no scripts) seen along -Z, its
    /// front (+Z, Vector3.ModelFront) to the camera, into a pixels x
    /// pixels texture with a transparent background, lit by a copy of light and drawn with environment when given (without
    /// them it is unlit and dark). Awaits one drawn frame; host is any node in the tree. Returns null where nothing is
    /// drawn (headless).
    /// </summary>
    public static async Task<ImageTexture?> Bake(Node3D model, Node host, int pixels = 256, Light3D? light = null, Environment? environment = null)
    {
        if (DisplayServer.GetName() == "headless") return null;
        Aabb box = Bounds(model);
        float side = ViewSize(box);
        var viewport = new SubViewport
        {
            Size = new Vector2I(pixels, pixels),
            TransparentBg = true,
            OwnWorld3D = true,
            RenderTargetUpdateMode = SubViewport.UpdateMode.Once,
        };
        // A plain copy of the nodes as they are (overrides kept), without scripts, signals or groups, which could move or
        // change it: not re-instantiated from its scene file, which would bring the scene's scripts back.
        var copy = (Node3D)model.Duplicate(0);
        copy.Transform = Transform3D.Identity;
        viewport.AddChild(copy);
        if (light != null)
        {
            var lamp = (Light3D)light.Duplicate();
            // Where the light is relative to the model, as the copy stands at the origin.
            lamp.Transform = light.IsInsideTree() && model.IsInsideTree() ? model.GlobalTransform.AffineInverse() * light.GlobalTransform : light.Transform;
            viewport.AddChild(lamp);
        }
        var camera = new Camera3D
        {
            Projection = Camera3D.ProjectionType.Orthogonal,
            Size = side,
            Near = 0.05f,
            Far = side * 2.0f + 1.0f,
            Position = box.GetCenter() + new Vector3(0, 0, side + 0.5f),
        };
        if (environment != null)
        {
            // A transparent background still needs the clear colour mode: a sky would fill it.
            var env = (Environment)environment.Duplicate();
            env.BackgroundMode = Environment.BGMode.ClearColor;
            camera.Environment = env;
        }
        viewport.AddChild(camera);
        camera.Current = true;
        host.AddChild(viewport);
        await host.ToSignal(RenderingServer.Singleton, RenderingServer.SignalName.FramePostDraw);
        Image? image = viewport.GetTexture().GetImage();
        viewport.QueueFree();
        if (image == null || image.IsEmpty()) return null;
        image.GenerateMipmaps();
        return ImageTexture.CreateFromImage(image);
    }

    /// <summary>
    /// The Sprite3D that shows the texture where the box is, the size the model is: it turns around Y to face the camera,
    /// cuts the transparent background off as opaque geometry does (no sorting), is unshaded (the light is in the texture)
    /// and casts no shadow (a turning quad's shadow turns with it).
    /// </summary>
    public static Sprite3D Sprite(Texture2D texture, Aabb box) => new()
    {
        Texture = texture,
        PixelSize = ViewSize(box) / texture.GetWidth(),
        Position = box.GetCenter(),
        Billboard = BaseMaterial3D.BillboardModeEnum.FixedY,
        AlphaCut = SpriteBase3D.AlphaCutMode.Discard,
        Shaded = false,
        CastShadow = GeometryInstance3D.ShadowCastingSetting.Off,
    };

    /// <summary>
    /// Draws the model nearer than distance (from the quad, at the model's centre) and the quad beyond it. margin is the
    /// hysteresis either side of the switch: a camera going out swaps at distance + margin, coming back at distance - margin,
    /// so standing on the line does not flicker. Every part of the model follows the quad (VisibilityParent), so the model
    /// swaps as one, however wide; a part's own ranges (hand-made LODs) still apply within it, and a part that already
    /// follows another node keeps it. The quad becomes the model's sibling, placed where the model is: the model needs a parent.
    /// </summary>
    public static void Link(Node3D model, Sprite3D quad, float distance, float margin = 0.0f)
    {
        quad.VisibilityRangeBegin = distance;
        quad.VisibilityRangeBeginMargin = margin;
        quad.Transform = model.Transform * quad.Transform;
        model.AddSibling(quad);
        var stack = new Stack<Node>();
        stack.Push(model);
        while (stack.Count > 0)
        {
            Node node = stack.Pop();
            if (node is GeometryInstance3D geometry && geometry.VisibilityParent.IsEmpty) geometry.VisibilityParent = geometry.GetPathTo(quad);
            foreach (Node child in node.GetChildren()) stack.Push(child);
        }
    }
}
