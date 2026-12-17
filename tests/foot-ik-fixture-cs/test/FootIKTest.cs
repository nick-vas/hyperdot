namespace FootIKCs.Tests;

using System.Collections.Generic;
using System.Threading.Tasks;
using GdUnit4;
using Godot;
using static GdUnit4.Assertions;

// The C# twins of the foot placement templates on tests/Test-Rigging.ps1's scenes (tests/rigging/stand.gd): a two-legged
// skeleton, its legs bent by TwoBoneIK3D, on flat ground, a slope across its legs, a slope along them with one foot
// forward, and a step under one foot. Each ankle ends within 5 mm of AnkleHeight above the ground, the sole within 2
// degrees of the ground's slope, and each knee bent forward.
[TestSuite]
[RequireGodotRuntime]
public class FootIKTest
{
    const float Ankle = 0.08f;
    const int Ticks = 120;
    static readonly (string Side, float X)[] Legs = [("L", -0.1f), ("R", 0.1f)];
    static SceneTree Tree => (SceneTree)Engine.GetMainLoop();

    static void Ground(Node3D world, Vector3 origin, Vector3 rotationDegrees, Vector3 size)
    {
        var body = new StaticBody3D { Position = origin, RotationDegrees = rotationDegrees };
        body.AddChild(new CollisionShape3D { Shape = new BoxShape3D { Size = size }, Position = new Vector3(0, -size.Y / 2, 0) });
        world.AddChild(body);
    }

    static Skeleton3D Character(Node3D world, float stride)
    {
        var character = new Node3D();
        world.AddChild(character);
        var skeleton = new Skeleton3D { ModifierCallbackModeProcess = Skeleton3D.ModifierCallbackModeProcessEnum.Physics };
        character.AddChild(skeleton);
        int hips = skeleton.AddBone("hips");
        skeleton.SetBoneRest(hips, new Transform3D(Basis.Identity, new Vector3(0, 1, 0)));
        foreach (var (side, x) in Legs)
        {
            int thigh = skeleton.AddBone($"thigh.{side}");
            skeleton.SetBoneParent(thigh, hips);
            skeleton.SetBoneRest(thigh, new Transform3D(Basis.Identity, new Vector3(x, 0, 0)));
            int shin = skeleton.AddBone($"shin.{side}");
            skeleton.SetBoneParent(shin, thigh);
            skeleton.SetBoneRest(shin, new Transform3D(Basis.Identity, new Vector3(0, -0.45f, 0)));
            int foot = skeleton.AddBone($"foot.{side}");
            skeleton.SetBoneParent(foot, shin);
            skeleton.SetBoneRest(foot, new Transform3D(Basis.Identity, new Vector3(0, -0.45f, 0)));
        }
        skeleton.ResetBonePoses();
        // The "animation": the left leg forward and the right back, each foot turned back to flat.
        foreach (var (side, _) in Legs)
        {
            float swing = Mathf.DegToRad(side == "L" ? stride : -stride);
            skeleton.SetBonePoseRotation(skeleton.FindBone($"thigh.{side}"), new Quaternion(Vector3.Right, -swing));
            skeleton.SetBonePoseRotation(skeleton.FindBone($"foot.{side}"), new Quaternion(Vector3.Right, swing));
        }
        var placement = new FootPlacement { AnkleHeight = Ankle };
        var ik = new TwoBoneIK3D();
        var align = new FootAlign { Placement = placement };
        skeleton.AddChild(placement);
        skeleton.AddChild(ik);
        skeleton.AddChild(align);
        ik.SettingCount = Legs.Length;
        var targets = new Godot.Collections.Array<Node3D>();
        for (int i = 0; i < Legs.Length; i++)
        {
            var (side, x) = Legs[i];
            var target = new Marker3D();
            character.AddChild(target);
            targets.Add(target);
            var pole = new Marker3D { Position = new Vector3(x, 0.5f, 2f) };
            character.AddChild(pole);
            ik.SetRootBone(i, skeleton.FindBone($"thigh.{side}"));
            ik.SetMiddleBone(i, skeleton.FindBone($"shin.{side}"));
            ik.SetEndBone(i, skeleton.FindBone($"foot.{side}"));
            ik.SetTargetNode(i, ik.GetPathTo(target));
            ik.SetPoleNode(i, ik.GetPathTo(pole));
        }
        placement.Targets = targets;
        return skeleton;
    }

    /// <summary>Each foot's ankle against the ground under it, read when the modifiers' pose is there (SkeletonUpdated).</summary>
    static Dictionary<string, (float Error, float Tilt, float Knee)> Measure(Skeleton3D skeleton)
    {
        var space = skeleton.GetWorld3D().DirectSpaceState;
        var result = new Dictionary<string, (float, float, float)>();
        Transform3D toWorld = skeleton.GlobalTransform;
        foreach (var (side, _) in Legs)
        {
            Vector3 ankle = toWorld * skeleton.GetBoneGlobalPose(skeleton.FindBone($"foot.{side}")).Origin;
            Vector3 hip = toWorld * skeleton.GetBoneGlobalPose(skeleton.FindBone($"thigh.{side}")).Origin;
            Vector3 knee = toWorld * skeleton.GetBoneGlobalPose(skeleton.FindBone($"shin.{side}")).Origin;
            Basis sole = toWorld.Basis * skeleton.GetBoneGlobalPose(skeleton.FindBone($"foot.{side}")).Basis;
            var hit = space.IntersectRay(PhysicsRayQueryParameters3D.Create(ankle + Vector3.Up, ankle + Vector3.Down * 2));
            Vector3 normal = hit["normal"].AsVector3();
            float height = (ankle - hit["position"].AsVector3()).Dot(normal);
            Vector3 along = (ankle - hip).Normalized();
            Vector3 offLine = (knee - hip) - along * (knee - hip).Dot(along);
            result[side] = (height - Ankle, Mathf.RadToDeg(sole.Y.Normalized().AngleTo(normal)), offLine.Z);
        }
        return result;
    }

    static async Task Stand(string scene)
    {
        var world = new Node3D();
        Tree.Root.AddChild(world);
        float stride = 0f;
        switch (scene)
        {
            case "flat": Ground(world, Vector3.Zero, Vector3.Zero, new Vector3(20, 1, 20)); break;
            case "slope across": Ground(world, Vector3.Zero, new Vector3(0, 0, 20), new Vector3(20, 1, 20)); break;
            case "slope along, striding": Ground(world, Vector3.Zero, new Vector3(25, 0, 0), new Vector3(20, 1, 20)); stride = 25f; break;
            case "step":
                Ground(world, Vector3.Zero, Vector3.Zero, new Vector3(20, 1, 20));
                Ground(world, new Vector3(0.5f, 0.2f, 0), Vector3.Zero, new Vector3(1, 0.2f, 2));
                break;
        }
        Skeleton3D skeleton = Character(world, stride);
        Dictionary<string, (float Error, float Tilt, float Knee)>? measured = null;
        skeleton.SkeletonUpdated += () => measured = Measure(skeleton);
        for (int tick = 0; tick < Ticks; tick++) await Tree.ToSignal(Tree, SceneTree.SignalName.PhysicsFrame);
        await Tree.ToSignal(Tree, SceneTree.SignalName.ProcessFrame);
        world.QueueFree();
        AssertThat(measured is not null).OverrideFailureMessage("SkeletonUpdated never fired").IsTrue();
        foreach (var (side, value) in measured!)
        {
            string what = $"{scene}, {side} foot";
            AssertThat(Mathf.Abs(value.Error)).OverrideFailureMessage($"{what}: the ankle is {value.Error * 1000:0.0} mm off").IsLessEqual(0.005f);
            AssertThat(value.Tilt).OverrideFailureMessage($"{what}: the sole is {value.Tilt:0.0} degrees off the slope").IsLessEqual(2f);
            AssertThat(value.Knee).OverrideFailureMessage($"{what}: the knee is {value.Knee * 100:0.0} cm forward").IsGreaterEqual(0.01f);
        }
    }

    [TestCase]
    public async Task Flat() => await Stand("flat");

    [TestCase]
    public async Task Slope_across() => await Stand("slope across");

    [TestCase]
    public async Task Slope_along_striding() => await Stand("slope along, striding");

    [TestCase]
    public async Task Step_under_one_foot() => await Stand("step");
}
