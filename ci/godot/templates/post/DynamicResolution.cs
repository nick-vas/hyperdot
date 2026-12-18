// Dynamic resolution (#414): lowers the viewport's 3D render scale while the GPU takes longer than the budget, and raises
// it again when there is room. The C# twin of templates/post/dynamic_resolution.gd (copy one, not both, as each declares
// the class); tests/Test-PostProcessingCs.ps1 runs it.
//
// Add it as a child of anything in the game's scene. It reads the GPU time Godot measures for the viewport, not the frame
// time: a lower 3D scale only helps when the GPU is the bottleneck, and a frame slowed by scripts or physics would
// otherwise drive the scale to its floor for nothing. The time is the whole viewport's, the UI and screen shaders
// included, which the scale does not shrink: set BudgetMs with them in. Only the 3D scene is scaled; the UI stays sharp. On Forward+ set
// the viewport's Scaling3DMode to FSR 1.0 (rendering/scaling_3d/mode) so the lower scale is upscaled well; Mobile and
// Compatibility upscale bilinearly whatever the setting.
#nullable enable
using Godot;

[GlobalClass]
public partial class DynamicResolution : Node
{
    /// <summary>The GPU time to stay under, in milliseconds: 16.6 for 60 frames a second, 33.3 for 30.</summary>
    [Export] public double BudgetMs { get; set; } = 16.6;
    /// <summary>The lowest 3D scale: below 0.5 the picture turns to mush even with FSR.</summary>
    [Export(PropertyHint.Range, "0.25,1,0.05")] public float MinScale { get; set; } = 0.5f;
    [Export(PropertyHint.Range, "0.25,2,0.05")] public float MaxScale { get; set; } = 1.0f;
    /// <summary>How much the scale changes in one step.</summary>
    [Export(PropertyHint.Range, "0.01,0.25,0.01")] public float Step { get; set; } = 0.05f;
    /// <summary>Frames averaged before each decision: at most one step per window, so the scale does not flicker.</summary>
    [Export(PropertyHint.Range, "1,240")] public int Window { get; set; } = 30;
    /// <summary>Raise the scale only when the average is under BudgetMs * Headroom. A step up from 0.5 to 0.55 costs about
    /// 21% more pixels, so with 0.8 the step up stays under budget and the scale does not swing back and forth.</summary>
    [Export(PropertyHint.Range, "0.5,0.95,0.05")] public double Headroom { get; set; } = 0.8;

    double _sum;
    int _count;

    public override void _Ready() => RenderingServer.ViewportSetMeasureRenderTime(GetViewport().GetViewportRid(), true);

    public override void _Process(double delta)
    {
        Viewport viewport = GetViewport();
        double ms = RenderingServer.ViewportGetMeasuredRenderTimeGpu(viewport.GetViewportRid());
        if (ms <= 0) return;
        _sum += ms;
        _count++;
        if (_count < Window) return;
        viewport.Scaling3DScale = NextScale(viewport.Scaling3DScale, _sum / _count);
        _sum = 0;
        _count = 0;
    }

    /// <summary>The scale for the next window, from the current one and the average GPU time of the last window.</summary>
    public float NextScale(float scale, double averageMs)
    {
        // Never against the budget: over it the scale does not rise, under it it does not fall, even when a settings menu
        // set it outside MinScale and MaxScale.
        if (averageMs > BudgetMs) return Mathf.Min(scale, Mathf.Max(MinScale, Snap((double)scale - Step)));
        if (averageMs < BudgetMs * Headroom) return Mathf.Max(scale, Mathf.Min(MaxScale, Snap((double)scale + Step)));
        return scale;
    }

    // Rounded in double, then made a float: in float arithmetic 0.95 snapped to 0.0001 comes out as 0.95000005.
    static float Snap(double scale) => (float)System.Math.Round(scale, 4);
}
