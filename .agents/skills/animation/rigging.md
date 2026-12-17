# Rigging in Godot 4.8: IK, feet, ragdolls, secondary motion, faces and retargeting

Everything here that says *tested* is run by `tests/Test-Rigging.ps1` (GDScript) and `tests/Test-FootIKCs.ps1` (C#) on
Godot 4.8, headless; the engine classes named in backticks are checked to exist. What says *not run here* is from Godot's
class reference only.

## 1. Modifiers, the 4.3+ way

Since 4.3 everything that changes a pose after the animation is a `SkeletonModifier3D` child of the `Skeleton3D`. The
skeleton runs them in tree order on the pose the `AnimationMixer` left, each on the result of the one before, and blends
each by its `influence` (0 to 1). Older material reaches for APIs that still load but are deprecated; `doctor` warns on
all but the physical-bone calls (their names are also `PhysicalBoneSimulator3D`'s) in the game's own files:

| Old | Deprecated since | Now |
|---|---|---|
| `SkeletonIK3D` | 4.0 | an IK modifier (section 2) |
| `set_bone_global_pose_override` and the rest of the pose override | 4.3 | `set_bone_global_pose` from your own modifier |
| `Skeleton3D.physical_bones_start_simulation` and the other `physical_bones_*` | 4.3 | the same calls on a `PhysicalBoneSimulator3D` child of the skeleton |
| `Skeleton3D.animate_physical_bones` | 4.3 | that simulator's `active` |
| `_process_modification()` | 4.5 | `_process_modification_with_delta(delta)` |

Traps:

- **A modifier's result is not kept** (tested). Outside `Skeleton3D.skeleton_updated` (or a modifier's
  `modification_processed`), `get_bone_global_pose` returns the pose *without* the modifiers. A test or a gameplay read of
  where the hand is must happen in that signal.
- Set the skeleton's `modifier_callback_mode_process` to Physics when a modifier casts rays (foot placement): physics
  queries belong in the physics step.
- A typed exported array (`Array[StringName]`) refuses an untyped literal assigned from code (met writing the test); build
  a typed local first.
- An imported rig often carries a scale (0.01 on a Mixamo armature). Bone rests are in the skeleton's units: turn them
  into world units through the skeleton's `global_transform` before comparing them with rays or targets.

A custom modifier is a script on a `SkeletonModifier3D` child, placed in the order it should run:

```gdscript
extends SkeletonModifier3D

func _process_modification_with_delta(delta: float) -> void:
	var skeleton := get_skeleton()
	var bone := skeleton.find_bone("spine")
	var pose := skeleton.get_bone_global_pose(bone)
	pose.basis = Basis(Vector3.RIGHT, deg_to_rad(10.0)) * pose.basis   # lean forward 10 degrees, over the animation
	skeleton.set_bone_global_pose(bone, pose)
```

```csharp
[GlobalClass]
public partial class Lean : SkeletonModifier3D
{
    public override void _ProcessModificationWithDelta(double delta)
    {
        Skeleton3D skeleton = GetSkeleton();
        int bone = skeleton.FindBone("spine");
        Transform3D pose = skeleton.GetBoneGlobalPose(bone);
        pose.Basis = new Basis(Vector3.Right, Mathf.DegToRad(10f)) * pose.Basis;
        skeleton.SetBoneGlobalPose(bone, pose);
    }
}
```

## 2. Which IK solver

All are `SkeletonModifier3D`s; the IK ones derive from `IKModifier3D` and keep a list of settings, one per chain, set by
index (`set_root_bone(0, ...)`, `set_target_node(0, path)`; in the inspector `settings/0/...`).

| Need | Node | Since | Notes |
|---|---|---|---|
| Arm or leg (two bones, a knee or elbow) | `TwoBoneIK3D` | 4.6 | needs a pole node (where the knee points); deterministic, no iterations. Tested below |
| Spine, tail, tentacle (a chain) | `FABRIK3D` | 4.6 | position based; precise, but zig-zags when the target comes close to the root |
| A chain with joint limits | `CCDIK3D` | 4.6 | rotation based; smoother than FABRIK3D with limits; can flip near the root |
| A soft, organic chain | `JacobianIK3D` | 4.6 | all joints at once, natural; converges slowly, so it lags fast targets |
| Bones along a curve | `SplineIK3D` | 4.6 | follows a `Path3D`; for snakes, ropes, a whip |
| Head and eyes | `LookAtModifier3D` | 4.4 | limits and time-based easing built in. Tested below |
| Aim a weapon or a hand | `AimModifier3D` | 4.5 | a `BoneConstraint3D` |
| Copy or convert another bone's transform | `CopyTransformModifier3D`, `ConvertTransformModifier3D` | 4.5 | gears, mirrored parts, a forearm twist |
| Spread twist along a limb | `BoneTwistDisperser3D` | 4.6 | stops candy-wrapper forearms |
| Cap how fast bones turn | `LimitAngularVelocityModifier3D` | 4.6 | after an IK, so a target that jumps does not snap the limb |
| Put a target on a bone | `ModifierBoneTarget3D` | 4.5 | e.g. a `Path3D` riding the hips for `SplineIK3D` |

`IterateIK3D` is the base of the three iterative solvers and `ChainIK3D` of every chain solver; you place the concrete
ones. A pole for `TwoBoneIK3D` sits in front of the knee and well away from the leg's line; a pole near that line flips
the knee.

`LookAtModifier3D` (tested): set `forward_axis` to the head bone's forward and `use_angle_limitation`. Its
`primary_limit_angle` is the **whole** range: 120 degrees lets the head turn 60 either way, and a target at 80 or 150
degrees stops it at 60. `duration` above 0 eases the turn (`transition_type`, `ease_type`).

## 3. Feet on uneven ground

Copy `${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/animation/foot_placement.gd` and `foot_align.gd` (C#: `FootPlacement.cs`,
`FootAlign.cs`) and set them up under the `Skeleton3D`, in this order:

1. `FootPlacement`: `feet` (the ankle bones), `targets` (one `Marker3D` per foot, anywhere under the character),
   `hips`, `ankle_height` (ankle above the sole, measured on the rig standing on flat ground), `ground_mask`.
2. `TwoBoneIK3D`: one setting per leg, root the thigh, middle the shin, end the foot, its target the marker above, its
   pole a marker in front of that knee.
3. `FootAlign`: `placement` pointing at the first.

Each physics step it casts a ray under each animated foot, puts the target `ankle_height` above the hit along the ground's
normal, lowers the hips until every target is within 99.5% of its leg's length (so the knee never locks), lets the IK
bend the legs, and tilts each foot's animated rotation onto the slope, keeping its turn (a toed-out foot stays toed out).
Tested on a 1.0 m hip height: flat ground, a 20 degree slope across the legs with the feet turned out 15 degrees, a 25
degree slope along them with a 25 degree stride, a 0.2 m step under one foot, and the step on a rig scaled 0.01. Every
ankle ends within 0.1 mm of its place, every sole within 0.1 degrees of the slope and every foot within 0.1 degrees of
its animated turn; with the modifiers off the feet miss by 20 to 248 mm.

- Turn the three off together (`active`, or `influence` to 0 over 0.1 s) while the character is airborne, and back on
  when it lands; otherwise the legs reach for the ground in mid-jump.
- `hips_speed` smooths the hips (12 per second settles in about 0.2 s); snapping pops on every step.
- A foot whose ray finds nothing (a ledge) stays as animated.

## 4. Ragdolls

`PhysicalBoneSimulator3D` (a child of the `Skeleton3D`) holds one `PhysicalBone3D` per simulated bone, each with its
collision shape and joint; the editor's Skeleton3D menu builds them ("Create Physical Skeleton"). Then:

- `physical_bones_start_simulation()` (on the simulator, not the skeleton) to go limp; `apply_central_impulse` on a
  bone for the hit that caused it.
- Blend with the simulator's `influence` (tested): 1 is the ragdoll, 0 gives back the animated pose to under 1 mm. In between
  it blends rotations, not positions, so 0.5 is not halfway in height: on a falling pole the top was at 1.1 m standing,
  about 0.4 m fallen and about 0.9 m at 0.5. Ramp it, do not jump it.
- Getting up: play the get-up clip from the pose the body landed in (face up or face down), ramp `influence` from 1 to 0
  over 0.2 to 0.4 s, then `physical_bones_stop_simulation()`.

## 5. Secondary motion: hair, tails, capes

`SpringBoneSimulator3D` swings a chain of bones and pulls it back to the animated pose: per setting a root and an end bone
(`set_extend_end_bone` and `set_end_bone_length` give the last bone a tip), `stiffness`, `drag`, `gravity`, `radius`,
each with a curve along the chain. Collisions are its own children (`SpringBoneCollisionSphere3D`,
`SpringBoneCollisionCapsule3D`, `SpringBoneCollisionPlane3D`), not physics bodies. Never scale the skeleton.

Tested with the defaults (stiffness 1, drag 0.4, no gravity) on a 0.6 m tail: after the character jumps 1 m in one
frame the tip trails 0.96 m behind and settles within 5 mm in 40 frames (0.67 s). **Call `reset()` after any teleport,
respawn or cut**: with it the tip stays on its place (0.0 mm); without it hair whips across the screen.

## 6. Faces and blend shapes

A mesh's blend shapes (morph targets) come from the import; `MeshInstance3D.set_blend_shape_value(index, weight)` with
`find_blend_shape_by_name`, or an animation track of type `TYPE_BLEND_SHAPE` whose path is `Mesh:shape_name` (tested: keyed
0 to 1 over a second, it reads 0.25 at 0.25 s). Faces are blend shapes driven by tracks: visemes for speech, a small
set of expressions blended on top (`AnimationNodeAdd2`). Eyes and skin need subsurface scattering: the `materials` skill.

## 7. Retargeting (not run here)

On import (the scene's Advanced Import Settings, the skeleton's Retarget section) a `BoneMap` with
`SkeletonProfileHumanoid` renames the bones to Godot's humanoid names, so clips from one humanoid rig play on another.
At runtime `RetargetModifier3D` (4.4) copies poses between skeletons that share a profile. Retarget once on import
rather than per frame where you can.

## 8. Cloth (not run here)

`SoftBody3D` simulates a mesh as cloth. It is costly and its collisions are limited; for capes, skirts and flags in a
game, give them a few bones and swing those with `SpringBoneSimulator3D` (section 5), and keep `SoftBody3D` for a hero
flag or a curtain that is the point of the shot. Measure either with `bench`.

## 9. Built from patterns (not run here)

- **Motion warping:** a vault or an attack whose root motion must end on a target. Scale the clip's remaining root
  translation by (distance still to go) / (distance the clip still covers) each tick, and turn towards the target over
  the clip's first frames; never scale more than about 1.3 either way or feet slide.
- **Pose search, a first step to motion matching:** for each clip keep sampled features (feet positions and velocities,
  the next 0.5 s of root trajectory); every few ticks find the nearest sample to the character's current features and
  the stick, and cross-fade there. A reference to understand it, not a product: a full system needs much data.
- **Procedural steps:** a leg's target stays planted until the body moves more than a stride from it, then moves to a
  point ahead (a raycast) over a few ticks along an arc; legs alternate. With `TwoBoneIK3D` per leg this makes spiders
  and mechs.
- **Procedural recoil:** a spring (a value pulled back to 0 with damping) on the weapon bone's rotation, kicked on each
  shot, applied from a custom modifier after the animation (section 1).

## 10. Not in Godot 4.8

| Missing | Use instead |
|---|---|
| A control rig (rig logic authored as a graph) | a chain of modifiers in tree order, and custom ones in code |
| Full-body IK as one solver | a solver per limb and the spine, with the hips moved first (section 3 does this for legs) |
| Motion matching | state machines and blend spaces (SKILL.md), and pose search as a reference (section 9) |
| Strand hair and grooms | hair cards (textured strips with alpha) on spring bones |
