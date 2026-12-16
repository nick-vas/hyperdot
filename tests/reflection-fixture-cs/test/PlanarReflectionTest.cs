namespace ReflectionCs.Tests;

using System.Threading.Tasks;
using GdUnit4;
using Godot;
using static GdUnit4.Assertions;

// The C# twin of the planar reflection template mirrors the camera as the GDScript one does: tests/Test-Shadows.ps1
// draws the GDScript one under every renderer and checks the numbers below against it (the same camera, the same
// expected mirror), so the two templates agree.
[TestSuite]
[RequireGodotRuntime]
public class PlanarReflectionTest
{
    static SceneTree Tree => (SceneTree)Engine.GetMainLoop();

    // The camera of tests/Test-Shadows.ps1's planar scene: at (2, 2, 4), looking at (-0.5, 0, 0).
    static Transform3D Camera => new Transform3D(Basis.Identity, new Vector3(2, 2, 4)).LookingAt(new Vector3(-0.5f, 0, 0), Vector3.Up);

    static void AssertNear(Vector3 got, Vector3 want, string what) =>
        AssertThat(got.DistanceTo(want)).OverrideFailureMessage($"{what}: {got}, not {want}").IsLess(1e-4f);

    [TestCase]
    public void Mirrors_the_camera_in_the_plane()
    {
        Transform3D view = Camera;
        Transform3D mirror = PlanarReflection.Reflect(view, 0.5f);
        AssertNear(mirror.Origin, new Vector3(2, -1, 4), "the mirrored camera's place");
        // It looks the way the camera's view bounces off the plane: forward and up flipped in y.
        Vector3 forward = -view.Basis.Z;
        AssertNear(-mirror.Basis.Z, new Vector3(forward.X, -forward.Y, forward.Z), "the mirrored camera's forward");
        AssertNear(mirror.Basis.Y, new Vector3(view.Basis.Y.X, -view.Basis.Y.Y, view.Basis.Y.Z), "the mirrored camera's up");
        // A camera's basis stays right-handed (the picture is mirrored left to right instead, and the shader flips it back).
        AssertThat(mirror.Basis.Determinant()).OverrideFailureMessage($"determinant {mirror.Basis.Determinant()}").IsGreater(0.999f);
        AssertThat(mirror.Basis.Determinant()).IsLess(1.001f);
        Transform3D back = PlanarReflection.Reflect(mirror, 0.5f);
        AssertNear(back.Origin, view.Origin, "mirrored twice: the place");
        AssertNear(back.Basis.X, view.Basis.X, "mirrored twice: right");
        AssertNear(back.Basis.Z, view.Basis.Z, "mirrored twice: back");
    }

    [TestCase]
    public async Task Follows_the_camera_into_a_viewport_the_mirror_samples()
    {
        var world = new Node3D();
        Tree.Root.AddChild(world);
        try
        {
            // A graded scene: the mirror must draw linear and without glow, since the main camera grades the reflection.
            var graded = new Godot.Environment { TonemapMode = Godot.Environment.ToneMapper.Aces, GlowEnabled = true };
            var holder = new WorldEnvironment { Environment = graded, CameraAttributes = new CameraAttributesPractical { ExposureMultiplier = 0.5f } };
            world.AddChild(holder);
            var camera = new Camera3D { Fov = 60, Near = 0.1f, Far = 200 };
            world.AddChild(camera);
            camera.GlobalTransform = Camera;
            var material = new ShaderMaterial { Shader = GD.Load<Shader>("res://test/planar_reflection.gdshader") };
            var floor = new MeshInstance3D { Mesh = new PlaneMesh { Size = new Vector2(20, 20) }, MaterialOverride = material, Layers = 2 };
            world.AddChild(floor);
            var reflection = new PlanarReflection { MainCamera = camera, Mirror = floor };
            world.AddChild(reflection);
            await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
            camera.GlobalTransform = camera.GlobalTransform.Translated(new Vector3(1, 0.5f, 0));
            await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
            await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
            AssertNear(reflection.MirrorCamera!.GlobalTransform.Origin, PlanarReflection.Reflect(camera.GlobalTransform, 0).Origin, "the mirrored camera after the camera moved");
            AssertThat(reflection.MirrorCamera!.Fov).IsEqual(60f);
            AssertThat(reflection.MirrorCamera!.CullMask).IsEqual(1u);
            Godot.Environment? own = reflection.MirrorCamera!.Environment;
            AssertThat(own is not null && own != graded && own.TonemapMode == Godot.Environment.ToneMapper.Linear && !own.GlowEnabled)
                .OverrideFailureMessage($"the mirror's Environment: {own?.TonemapMode} glow {own?.GlowEnabled}").IsTrue();
            // Its own neutral exposure, or the WorldEnvironment's would apply twice.
            AssertThat(reflection.MirrorCamera!.Attributes is not null && reflection.MirrorCamera!.Attributes != holder.CameraAttributes)
                .OverrideFailureMessage("the mirror takes the WorldEnvironment's exposure").IsTrue();
            // A change at run time (a time of day) reaches the mirror's copy.
            graded.BackgroundColor = new Color(0, 0.9f, 0);
            await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
            await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
            AssertThat(reflection.MirrorCamera!.Environment!.BackgroundColor.IsEqualApprox(new Color(0, 0.9f, 0)))
                .OverrideFailureMessage($"the mirror's background stayed {reflection.MirrorCamera!.Environment!.BackgroundColor}").IsTrue();
            AssertThat(material.GetShaderParameter("reflection").As<Texture2D>()).IsEqual(reflection.Viewport!.GetTexture());
            Vector2 screen = reflection.GetViewport().GetVisibleRect().Size;
            AssertThat(reflection.Viewport!.Size).IsEqual(new Vector2I((int)(screen.X * 0.5f), (int)(screen.Y * 0.5f)));
        }
        finally
        {
            world.QueueFree();
            await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
        }
    }
}
