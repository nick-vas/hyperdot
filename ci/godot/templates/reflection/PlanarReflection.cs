// Planar reflection (#408): a second camera, mirrored in a horizontal plane, renders into a SubViewport every frame, and
// the plane's planar_reflection.gdshader samples that picture where the plane is on screen. Copied from the kit's
// templates/reflection; planar_reflection.gd is its GDScript twin. tests/Test-Shadows.ps1 draws the GDScript one under
// every renderer; tests/Test-PlanarReflectionCs.ps1 checks this one mirrors the same way.
//
// Put the reflecting plane on a render layer of its own and leave that layer out of ReflectLayers, or the mirrored
// camera draws the plane over everything. Godot's Camera3D has no oblique near plane, so what is under the plane can
// show in the reflection: keep the plane's underside empty, or the scene's floor above it.
#nullable enable
using Godot;

[GlobalClass]
public partial class PlanarReflection : Node3D
{
    /// <summary>The camera whose view is mirrored; the viewport's current 3D camera when unset.</summary>
    [Export] public Camera3D? MainCamera { get; set; }

    /// <summary>The reflecting plane: a horizontal mesh whose material is a ShaderMaterial with planar_reflection.gdshader.</summary>
    [Export] public MeshInstance3D? Mirror { get; set; }

    /// <summary>What the mirrored camera draws.</summary>
    [Export(PropertyHint.Layers3DRender)] public uint ReflectLayers { get; set; } = 1;

    /// <summary>The reflection's size against the screen: 0.5 renders a quarter of the pixels.</summary>
    [Export(PropertyHint.Range, "0.25,1.0")] public float ResolutionScale { get; set; } = 0.5f;

    public SubViewport? Viewport { get; private set; }
    public Camera3D? MirrorCamera { get; private set; }

    // The grade the main camera applies to the whole frame, the reflection included: the mirror leaves it out.
    static readonly StringName[] Grade = ["tonemap_mode", "tonemap_exposure", "tonemap_white", "glow_enabled", "adjustment_enabled"];

    Environment? _graded;
    Environment? _gradedFrom;
    readonly System.Collections.Generic.List<StringName> _copied = [];
    readonly CameraAttributesPractical _neutralExposure = new();
    readonly bool _compatibility = RenderingServer.GetCurrentRenderingMethod() == "gl_compatibility";

    // After the camera's own controller has moved it this frame (process priority 0 by default), or the reflection lags
    // a frame behind.
    public PlanarReflection() => ProcessPriority = 100;

    public override void _Ready()
    {
        Viewport = new SubViewport { RenderTargetUpdateMode = SubViewport.UpdateMode.Always };
        AddChild(Viewport);
        MirrorCamera = new Camera3D();
        Viewport.AddChild(MirrorCamera);
        if (Mirror is null)
        {
            GD.PushWarning($"PlanarReflection {GetPath()}: set Mirror to the reflecting MeshInstance3D");
            SetProcess(false);
            return;
        }
        if (Mirror.GetActiveMaterial(0) is not ShaderMaterial material)
        {
            GD.PushWarning($"PlanarReflection {GetPath()}: {Mirror.Name} needs a ShaderMaterial with planar_reflection.gdshader");
            SetProcess(false);
            return;
        }
        material.SetShaderParameter("reflection", Viewport.GetTexture());
        Sync();
    }

    public override void _Process(double delta) => Sync();

    /// <summary>Follows the main camera: the same lens, mirrored in the plane, at the screen's shape.</summary>
    public void Sync()
    {
        Camera3D? camera = MainCamera ?? GetViewport().GetCamera3D();
        if (camera is null || Mirror is null || Viewport is null || MirrorCamera is null)
        {
            return;
        }
        Vector2 screen = GetViewport().GetVisibleRect().Size;
        Viewport.Size = new Vector2I(Mathf.Max(1, (int)(screen.X * ResolutionScale)), Mathf.Max(1, (int)(screen.Y * ResolutionScale)));
        MirrorCamera.CullMask = ReflectLayers;
        MirrorCamera.Projection = camera.Projection;
        MirrorCamera.Fov = camera.Fov;
        MirrorCamera.Size = camera.Size;
        MirrorCamera.Near = camera.Near;
        MirrorCamera.Far = camera.Far;
        MirrorCamera.KeepAspect = camera.KeepAspect;
        MirrorCamera.HOffset = camera.HOffset;
        MirrorCamera.VOffset = camera.VOffset;
        MirrorCamera.Environment = MirrorEnvironment(camera);
        // The SubViewport shares the scene's World3D, so without attributes of its own the mirror takes the
        // WorldEnvironment's exposure. Forward+ and Mobile expose the floor's emission again, so the mirror draws
        // unexposed there; Compatibility does not, so there it keeps the scene's (tests/Test-Shadows.ps1 measures both).
        MirrorCamera.Attributes = _compatibility ? null : _neutralExposure;
        MirrorCamera.GlobalTransform = Reflect(camera.GlobalTransform, Mirror.GlobalPosition.Y);
    }

    // The picture the floor shows is tonemapped and glows again by the main camera: the mirror draws with the scene's
    // Environment but linear tonemapping and no glow, so the grade applies once. Copied every frame, so a change made at
    // run time (a time of day moving the sky, the fog or the ambient light) reaches the reflection.
    Environment? MirrorEnvironment(Camera3D camera)
    {
        Environment? source = camera.Environment ?? camera.GetWorld3D()?.Environment;
        if (source is null)
        {
            return null;
        }
        if (_graded is null || source != _gradedFrom)
        {
            _gradedFrom = source;
            _graded = new Environment();
            _copied.Clear();
            foreach (Godot.Collections.Dictionary property in source.GetPropertyList())
            {
                StringName name = property["name"].AsStringName();
                string text = name.ToString();
                bool stored = (property["usage"].AsInt64() & (long)PropertyUsageFlags.Storage) != 0;
                if (stored && System.Array.IndexOf(Grade, name) < 0 && text != "script" && !text.StartsWith("resource_", System.StringComparison.Ordinal))
                {
                    _copied.Add(name);
                }
            }
        }
        foreach (StringName name in _copied)
        {
            _graded.Set(name, source.Get(name));
        }
        return _graded;
    }
    /// <summary>A camera transform mirrored in the plane y = height. Mirroring flips the basis to left-handed; negating X
    /// makes it right-handed again, which mirrors the picture left to right (the shader flips it back).</summary>
    public static Transform3D Reflect(Transform3D view, float height)
    {
        Vector3 x = view.Basis.X;
        Vector3 y = view.Basis.Y;
        Vector3 z = view.Basis.Z;
        var basis = new Basis(new Vector3(-x.X, x.Y, -x.Z), new Vector3(y.X, -y.Y, y.Z), new Vector3(z.X, -z.Y, z.Z));
        return new Transform3D(basis, new Vector3(view.Origin.X, 2f * height - view.Origin.Y, view.Origin.Z));
    }
}
