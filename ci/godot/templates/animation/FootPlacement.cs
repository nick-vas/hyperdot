// Foot placement (#415), first of three modifiers under a character's Skeleton3D, in this order:
//   FootPlacement  casts a ray under each animated foot, moves that leg's IK target onto the ground and lowers the hips
//                  so the foot that has to reach down can;
//   TwoBoneIK3D    one setting per leg (thigh, shin, foot), each with this node's target and a pole in front of the knee;
//   FootAlign      (FootAlign.cs) turns each foot to the ground's slope.
// The C# twin of the kit's templates/animation/foot_placement.gd. tests/Test-Rigging.ps1 checks the GDScript one and
// tests/Test-FootIKCs.ps1 this one on the same scenes: flat ground, slopes across and along, and a step, each ankle within
// 5 mm of its place above the ground with the sole flat on it, and each knee bent forward.
//
// Modifiers run in tree order after the AnimationMixer, each on the pose the previous one left. Their result is not kept:
// outside Skeleton3D.SkeletonUpdated, GetBoneGlobalPose returns the pose without them. Set the skeleton's
// ModifierCallbackModeProcess to Physics, so the rays are cast in the physics step. Turn this node, the IK and FootAlign
// off together (Active, or Influence 0) while the character is in the air.
#nullable enable
using Godot;

[GlobalClass]
public partial class FootPlacement : SkeletonModifier3D
{
    /// <summary>The foot bones (the ankle joint), one per leg.</summary>
    [Export] public Godot.Collections.Array<StringName> Feet { get; set; } = new() { "foot.L", "foot.R" };
    /// <summary>One IK target per foot, in the same order: the Node3D each TwoBoneIK3D setting's target node points at.</summary>
    [Export] public Godot.Collections.Array<Node3D> Targets { get; set; } = new();
    /// <summary>The bone the whole body hangs from; lowered so a leg can reach a foot placed below where it was animated.</summary>
    [Export] public StringName Hips { get; set; } = "hips";
    /// <summary>How high the ankle joint sits above the sole, measured on the rig standing on flat ground.</summary>
    [Export] public float AnkleHeight { get; set; } = 0.08f;
    /// <summary>How far above and below the animated foot the ray looks for ground.</summary>
    [Export] public float ReachUp { get; set; } = 0.5f;
    [Export] public float ReachDown { get; set; } = 0.6f;
    /// <summary>The physics layers that count as ground.</summary>
    [Export(PropertyHint.Layers3DPhysics)] public uint GroundMask { get; set; } = 1;
    /// <summary>How fast the hips follow (per second; 0 snaps). Snapping pops on every step; 10 to 15 settles in about 0.2 s.</summary>
    [Export] public float HipsSpeed { get; set; } = 12f;
    /// <summary>The share of the leg's length a placed foot may be from its hip: below 1, so the knee never locks straight.</summary>
    [Export(PropertyHint.Range, "0.9,1.0")] public float Reach { get; set; } = 0.995f;

    /// <summary>The ground normal under each foot in this frame (world space), for FootAlign; up where a ray found nothing.</summary>
    public Vector3[] Normals { get; private set; } = [];
    /// <summary>Each foot's animated rotation in the skeleton's space, before the IK bent the leg, for FootAlign.</summary>
    public Basis[] Animated { get; private set; } = [];

    float _drop;

    public override void _ProcessModificationWithDelta(double delta)
    {
        Skeleton3D skeleton = GetSkeleton();
        if (skeleton is null || Targets.Count != Feet.Count) return;
        PhysicsDirectSpaceState3D space = skeleton.GetWorld3D().DirectSpaceState;
        Transform3D toWorld = skeleton.GlobalTransform;
        Vector3 up = Vector3.Up;
        if (Normals.Length != Feet.Count) { Normals = new Vector3[Feet.Count]; Animated = new Basis[Feet.Count]; }
        var places = new Vector3[Feet.Count];
        float drop = 0f;
        for (int i = 0; i < Feet.Count; i++)
        {
            int footBone = skeleton.FindBone(Feet[i]);
            int shinBone = skeleton.GetBoneParent(footBone);
            int thighBone = skeleton.GetBoneParent(shinBone);
            Transform3D pose = skeleton.GetBoneGlobalPose(footBone);
            Animated[i] = pose.Basis;
            Vector3 foot = toWorld * pose.Origin;
            var query = PhysicsRayQueryParameters3D.Create(foot + up * ReachUp, foot - up * ReachDown, GroundMask);
            var hit = space.IntersectRay(query);
            if (hit.Count == 0)
            {
                Normals[i] = up;
                places[i] = foot;
                continue;
            }
            Vector3 normal = hit["normal"].AsVector3();
            Normals[i] = normal;
            // The ankle sits AnkleHeight above the sole, along the slope's normal once the foot lies flat on it.
            Vector3 place = hit["position"].AsVector3() + normal * AnkleHeight;
            places[i] = place;
            // Lower the hips by d until the place is within reach of the hip: the smaller root of
            // d^2 + 2 d (v.up) + |v|^2 - length^2 = 0 with v = place - hip (see foot_placement.gd).
            Vector3 hip = toWorld * skeleton.GetBoneGlobalPose(thighBone).Origin;
            // In world units, like v: an imported rig often carries a scale (0.01 on a Mixamo armature).
            float length = Reach * ((toWorld.Basis * skeleton.GetBoneRest(shinBone).Origin).Length()
                + (toWorld.Basis * skeleton.GetBoneRest(footBone).Origin).Length());
            Vector3 v = place - hip;
            float b = v.Dot(up);
            float c = v.LengthSquared() - length * length;
            if (c > 0f && b * b - c >= 0f) drop = Mathf.Min(drop, b + Mathf.Sqrt(b * b - c));
        }
        // Only ever down: a foot placed higher than animated is reached by bending the knee more.
        _drop = HipsSpeed <= 0f ? drop : Mathf.Lerp(_drop, drop, 1f - Mathf.Exp(-HipsSpeed * (float)delta));
        int hipsBone = skeleton.FindBone(Hips);
        if (hipsBone >= 0)
        {
            Transform3D hipsPose = skeleton.GetBoneGlobalPose(hipsBone);
            hipsPose.Origin += toWorld.Basis.Inverse() * (up * _drop);
            skeleton.SetBoneGlobalPose(hipsBone, hipsPose);
        }
        for (int i = 0; i < Feet.Count; i++) Targets[i].GlobalPosition = places[i];
    }
}
