#nullable enable
namespace PostCs.Tests;

using System.Collections.Generic;
using System.Threading.Tasks;
using GdUnit4;
using Godot;
using static GdUnit4.Assertions;

// The C# twin of the dynamic resolution template, on tests/Test-PostProcessing.ps1's model GPU: one whose time grows with
// the pixels drawn (the scale squared). 25 ms at full scale against a 16.6 ms budget steps down to 0.8 and stays there,
// from 0.5 climbs to 0.75 and stays; a light scene climbs back to 1.0 and an impossible one stops at 0.5. Run headless,
// Godot measures no GPU time, and the node must then leave the scale alone rather than guess.
[TestSuite]
[RequireGodotRuntime]
public class DynamicResolutionTest
{
    static SceneTree Tree => (SceneTree)Engine.GetMainLoop();

    static List<float> Path(double fullScaleMs, float start)
    {
        var node = new DynamicResolution();
        var path = new List<float> { start };
        float scale = start;
        for (int i = 0; i < 30; i++)
        {
            scale = node.NextScale(scale, fullScaleMs * scale * scale);
            path.Add(scale);
        }
        node.Free();
        return path;
    }

    [TestCase]
    public void HeavySceneStepsDownToTheBudgetAndStays()
    {
        List<float> path = Path(25, 1.0f);
        AssertThat(path.GetRange(0, 6)).IsEqual(new List<float> { 1.0f, 0.95f, 0.9f, 0.85f, 0.8f, 0.8f });
        AssertThat(path.GetRange(5, 26).TrueForAll(s => s == 0.8f)).IsTrue();
    }

    [TestCase]
    public void FromTheFloorItClimbsOnlyWhileThereIsHeadroom()
    {
        List<float> path = Path(25, 0.5f);
        AssertThat(path[5]).IsEqual(0.75f);
        AssertThat(path.GetRange(5, 26).TrueForAll(s => s == 0.75f)).IsTrue();
    }

    [TestCase]
    public void ItStaysBetweenItsLimits()
    {
        AssertThat(Path(10, 0.5f)[^1]).IsEqual(1.0f);
        AssertThat(Path(100, 1.0f)[^1]).IsEqual(0.5f);
    }

    [TestCase]
    public void FromOutsideItsLimitsItNeverStepsAgainstTheBudget()
    {
        var node = new DynamicResolution();
        AssertThat(node.NextScale(0.4f, 1000)).IsEqual(0.4f);
        AssertThat(node.NextScale(1.2f, 0)).IsEqual(1.2f);
        AssertThat(node.NextScale(0.4f, 0)).IsEqual(0.45f);
        AssertThat(node.NextScale(1.2f, 1000)).IsEqual(1.15f);
        node.Free();
    }

    [TestCase]
    public async Task WithoutAMeasuredGpuTimeTheScaleIsLeftAlone()
    {
        Viewport viewport = Tree.Root;
        viewport.Scaling3DScale = 0.9f;
        var node = new DynamicResolution { Window = 2, BudgetMs = 0.0001 };
        Tree.Root.AddChild(node);
        for (int i = 0; i < 20; i++) await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
        float after = viewport.Scaling3DScale;
        node.QueueFree();
        viewport.Scaling3DScale = 1.0f;
        AssertThat(after).IsEqual(0.9f);
    }
}
