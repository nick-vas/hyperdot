#nullable enable
namespace GeometryCs.Tests;

using System.Threading.Tasks;
using GdUnit4;
using Godot;
using static GdUnit4.Assertions;

// The C# twin of the impostor template, as tests/Test-Geometry.ps1 runs the GDScript one (that one also bakes and
// draws, under a display; this runner is headless): the model's box, no texture without a renderer, the quad's set-up
// and the swap by distance.
[TestSuite]
[RequireGodotRuntime]
public class GeometryTest
{
    static SceneTree Tree => (SceneTree)Engine.GetMainLoop();

    // A trunk 3 m tall under a crown 4 m across, as tests/geometry/geometry.gd builds it.
    static Node3D MakeTree()
    {
        var tree = new Node3D { Name = "Tree" };
        tree.AddChild(new MeshInstance3D { Mesh = new CylinderMesh { TopRadius = 0.3f, BottomRadius = 0.4f, Height = 3.0f }, Position = new Vector3(0, 1.5f, 0) });
        tree.AddChild(new MeshInstance3D { Mesh = new SphereMesh { Radius = 2.0f, Height = 4.0f }, Position = new Vector3(0, 4.5f, 0) });
        return tree;
    }

    [TestCase]
    public void BoundsHoldTheWholeModel()
    {
        Node3D tree = MakeTree();
        Aabb box = Impostor.Bounds(tree);
        AssertFloat(box.Position.Y).IsEqualApprox(0.0f, 0.01f);
        AssertFloat(box.Size.X).IsEqualApprox(4.0f, 0.01f);
        AssertFloat(box.Size.Y).IsEqualApprox(6.5f, 0.01f);
        AssertFloat(box.Size.Z).IsEqualApprox(4.0f, 0.01f);
        AssertFloat(Impostor.ViewSize(box)).IsEqualApprox(6.5f, 0.01f);
        // A lamp's range (10 m) is not the model's size.
        tree.AddChild(new OmniLight3D { OmniRange = 10.0f, Position = new Vector3(0, 6, 0) });
        AssertFloat(Impostor.ViewSize(Impostor.Bounds(tree))).IsEqualApprox(6.5f, 0.01f);
        tree.Free();
    }

    [TestCase]
    public async Task BakeDrawsNothingHeadless()
    {
        Node3D tree = MakeTree();
        ImageTexture? texture = await Impostor.Bake(tree, Tree.Root, 64);
        AssertThat(texture == null).IsTrue();
        tree.Free();
    }

    [TestCase]
    public void SpriteStandsWhereTheModelIs()
    {
        Node3D tree = MakeTree();
        Aabb box = Impostor.Bounds(tree);
        var texture = ImageTexture.CreateFromImage(Image.CreateEmpty(256, 256, false, Image.Format.Rgba8));
        Sprite3D quad = Impostor.Sprite(texture, box);
        AssertFloat(quad.PixelSize).IsEqualApprox(6.5f / 256, 0.0001f);
        AssertThat(quad.Position.IsEqualApprox(new Vector3(0, 3.25f, 0))).IsTrue();
        AssertThat(quad.Billboard).IsEqual(BaseMaterial3D.BillboardModeEnum.FixedY);
        AssertThat(quad.AlphaCut).IsEqual(SpriteBase3D.AlphaCutMode.Discard);
        AssertThat(quad.Shaded).IsFalse();
        AssertThat(quad.CastShadow).IsEqual(GeometryInstance3D.ShadowCastingSetting.Off);
        quad.Free();
        tree.Free();
    }

    [TestCase]
    public void LinkSwapsByDistance()
    {
        var world = new Node3D();
        Tree.Root.AddChild(world);
        Node3D tree = MakeTree();
        tree.Position = new Vector3(0, 0, -30);
        world.AddChild(tree);
        Aabb box = Impostor.Bounds(tree);
        Sprite3D quad = Impostor.Sprite(ImageTexture.CreateFromImage(Image.CreateEmpty(64, 64, false, Image.Format.Rgba8)), box);
        // A hand-made LOD range on the crown is kept.
        ((GeometryInstance3D)tree.GetChild(1)).VisibilityRangeEnd = 25.0f;
        Impostor.Link(tree, quad, 40.0f, 2.0f);
        AssertThat(quad.GetParent() == world).IsTrue();
        AssertThat(quad.Position.IsEqualApprox(new Vector3(0, 3.25f, -30))).IsTrue();
        AssertFloat(quad.VisibilityRangeBegin).IsEqual(40.0f);
        AssertFloat(quad.VisibilityRangeBeginMargin).IsEqual(2.0f);
        foreach (Node child in tree.GetChildren()) AssertThat(child.GetNode(((GeometryInstance3D)child).VisibilityParent) == quad).IsTrue();
        AssertFloat(((GeometryInstance3D)tree.GetChild(0)).VisibilityRangeEnd).IsEqual(0.0f);
        AssertFloat(((GeometryInstance3D)tree.GetChild(1)).VisibilityRangeEnd).IsEqual(25.0f);
        world.Free();
    }
}
