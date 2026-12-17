// Foot alignment (#415), the third modifier after FootPlacement and TwoBoneIK3D (see FootPlacement.cs): the IK bent the
// leg and turned the foot with the shin, so this gives each foot back its animated rotation, tilted from up onto the
// ground's normal. It works with any rig's bone axes. The C# twin of templates/animation/foot_align.gd.
#nullable enable
using Godot;

[GlobalClass]
public partial class FootAlign : SkeletonModifier3D
{
    [Export] public FootPlacement? Placement { get; set; }

    public override void _ProcessModificationWithDelta(double delta)
    {
        Skeleton3D skeleton = GetSkeleton();
        if (skeleton is null || Placement is null || Placement.Animated.Length != Placement.Feet.Count) return;
        Basis toLocal = skeleton.GlobalBasis.Inverse();
        Vector3 up = (toLocal * Vector3.Up).Normalized();
        for (int i = 0; i < Placement.Feet.Count; i++)
        {
            int bone = skeleton.FindBone(Placement.Feet[i]);
            Transform3D pose = skeleton.GetBoneGlobalPose(bone);
            Vector3 normal = (toLocal * Placement.Normals[i]).Normalized();
            pose.Basis = new Basis(new Quaternion(up, normal)) * Placement.Animated[i];
            skeleton.SetBoneGlobalPose(bone, pose);
        }
    }
}
