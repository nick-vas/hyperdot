---
name: physics
description: Use when a Godot game has rigid bodies, vehicles, soft bodies, debris, destruction or impact effects (sparks, decals and sounds on a hit), when choosing between Jolt and GodotPhysics, or when bodies tunnel through walls, cars flip, objects never sleep or physics costs too many frames.
---

# Physics in Godot 4.8: engines, rigid bodies, vehicles, debris and impacts

Measured by `${CLAUDE_PLUGIN_ROOT}/tests/Test-Physics.ps1` (headless, 60 ticks a second, under each engine), whose
`tests/physics/physics.gd` holds every number here. Templates in `${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/physics/`:
`debris_pool.gd` (pooled debris and pre-cut fracture), `impacts.gd` (one surface table for hits) and `vehicle.gd` (a car
that stays on its wheels), with the C# twins `DebrisPool.cs`, `Impacts.cs` and `Vehicle.cs` (`tests/Test-PhysicsCs.ps1`).
Particles, flipbooks, soft particles and particle collision: the godot-shaders-vfx skill, particles.md. Whether physics
repeats exactly (lockstep, rollback, replays): the determinism skill, section 3; this skill does not repeat it.

## 1. Which engine runs

- `physics/3d/physics_engine` in `project.godot` picks it. **No setting, or `DEFAULT`, runs GodotPhysics3D**: a car
  scraping its body along the floor in a turn leaned 12 degrees under `"GodotPhysics3D"`, the same with the setting
  missing and with `DEFAULT`, and stayed level under `"Jolt Physics"`. Read the setting before saying which engine a
  game uses; never assume Jolt because the project is new. `doctor` notes (INFO) a project with 3D bodies and no
  explicit engine.
- Set it: Project Settings > Physics > 3D > Physics Engine, `3d/physics_engine="Jolt Physics"` under `[physics]`.
  `"Jolt Physics (Extension)"` is the old add-on, which `doctor` warns about on 4.4 or later (godot-addons skill).
- At runtime both report `PhysicsServer3D` as their class: tell them apart by the setting, not the server.
- Where they differed here: Jolt took under half the time for a heap of bodies and for dense cloth (sections 4 and 5;
  3 to 5 times less on the kit's machine). They agreed on sleeping, continuous collision, layers, contacts, and on cars
  riding on their wheels (`VehicleBody3D` casts its own rays for the suspension).

## 2. Rigid bodies

Godot's defaults: `mass` 1 kg, `gravity_scale` 1, `linear_damp` and `angular_damp` 0 on the body, added to the
project's `default_linear_damp` 0.1 and `default_angular_damp` 0.1 (Project Settings > Physics > 3D); `can_sleep` on,
`continuous_cd` off, `contact_monitor` off with `max_contacts_reported` 0; 60 physics ticks a second.

- **Sleep:** a body still for `time_before_sleep` 0.5 s (under `sleep_threshold_linear` 0.1 m/s and
  `sleep_threshold_angular` 8 degrees a second) sleeps. A 1 m box dropped from 2 m came to rest at 0.5 m and slept on
  tick 64, in both engines. A sleeping body costs almost nothing; one that never sleeps (`can_sleep` off, a script
  nudging it every tick, jitter on a slope) costs every tick.
- **Tunnelling:** a 5 cm ball at 60 m/s went through a 10 cm wall without `continuous_cd`, and stopped with it, at
  60 and at 300 m/s, in both engines. Turn it on for fast small things (bullets as bodies, thrown objects); fast
  bullets are better as ray casts.
- **Layers and masks:** a falling box landed only when its own mask held the floor's layer. A floor whose mask held the
  box's layer did not stop it (static bodies do not look). Give each kind of body its layer (world 1, player, enemies,
  debris) and set the mask on the thing that moves.
- **Contacts:** a box landing on a floor fired `body_entered` only with `contact_monitor` on and
  `max_contacts_reported` above 0 (both off by default), in both engines. Read contacts in `_integrate_forces` from
  `PhysicsDirectBodyState3D`.
- Never scale a `RigidBody3D` or its `CollisionShape3D`: size the shape. Move a body with forces, impulses or velocity;
  set its transform only to teleport it, or while it is frozen.

## 3. Vehicles (`VehicleBody3D`, `VehicleWheel3D`)

Godot's wheel defaults: `wheel_radius` 0.5 m, `wheel_rest_length` 0.15 m, `suspension_travel` 0.2 m,
`suspension_stiffness` 5.88, `suspension_max_force` 6000, `damping_compression` 0.83, `damping_relaxation` 0.88,
`wheel_friction_slip` 10.5, `wheel_roll_influence` 0.1. Forward is +Z; `engine_force`, `brake` and `steering` (radians)
are on the body; mark wheels `use_as_traction` and `use_as_steering`.

- **Godot's suspension cannot hold a car up.** A 1,200 kg car (a box 1.8 x 0.8 x 4.2 m, wheels of 0.35 m at 0.3 m
  below its middle) on the default `suspension_stiffness` 5.88 sat on its body (its middle at 0.39 m, the box's
  half-height 0.4) and touched the ground every tick of a straight run; at 20 it rode at 0.6 m and still touched; at 40
  it rode at 0.7 m and never touched. The spring scales with the mass, so the stiffness does not depend on it.
- **A heavy car needs more `suspension_max_force`.** 6,000 N a wheel does not scale: on stiffness 40 a 2,000 kg car
  rode at 0.72 m but touched the ground when driven, and from 2,600 kg it sat on its body. Give each wheel three to
  four times its share of the weight (3,000 kg on four wheels: 22,000 to 29,000 N); `vehicle.gd` does.

The car on stiffness 40 at 20 m/s, its front wheels (+Z) steering from the fifth second, rear drive; most roll, the
same under both engines:

| `wheel_roll_influence` | Steering 0.15 | Steering 0.3 |
|---|---|---|
| 0 | 0 degrees | 0.2 degrees |
| 0.05 | 1.3 degrees | 2.4 degrees |
| 0.1 (default) | 2.5 degrees | on its roof |
| 0.2 | 4.3 degrees | on its roof |
| 0.5 | 5.8 degrees | on its roof |
| 1.0 | 6.7 degrees | on its roof |

- **Hard steering at speed needs a roll influence of 0.05 or lower**, or steering that narrows with speed: Godot's 0.1
  held only in the gentle turn.
- `wheel_friction_slip` 2 (from 10.5) kept the car up at roll influence 0.1 (1.3 degrees at steering 0.3): the tyres
  slide before the car tips.
- **A lower centre of mass keeps the car up in a hard turn and leans it more in a gentle one:** 0.3 m lower
  (`center_of_mass_mode` custom, `center_of_mass` (0, -0.3, 0)), at roll influence 0.1, it rolled 12 degrees at steering
  0.3 instead of landing on its roof, but 7 at 0.15 instead of 2.5.
- `vehicle.gd` (`Vehicle`) does the rest: every wheel at `stiffness` 40 and `roll_influence` 0.1, steering that eases in
  (`steer_speed` 2 radians a second) and narrows to `steer_at_speed` 0.4 of `max_steer` (0.45) at `top_speed`
  (20 m/s), and a car on its side or roof slower than 1 m/s for `righting_time` 2 s put back on its wheels
  (`righted`). At full lock at speed it rolled 3 degrees; without the narrowing it rolled over and was righted.
  Dropped on its roof, it was righted 2.5 s later. Full braking (`brake_strength` 0.03 per kg) stopped it from 20 m/s
  in 2.4 s and 24 m.
- Arcade cars that must never flip: a `CharacterBody3D` or a ray-cast car of your own instead of `VehicleBody3D`.

## 4. Debris and destruction

Godot 4.8 has no destruction: it is a pattern. Pre-cut the mesh (Blender's Cell Fracture add-on, one object per cell,
exported as one scene with the whole object's origin) and swap the whole for its pieces on impact.

Milliseconds per physics tick for half-metre boxes falling in a heap (headless, on the kit's machine; the test holds
Jolt to under half of GodotPhysics at 1,600):

| Bodies | GodotPhysics | Jolt |
|---|---|---|
| 100 | under 2 | under 2 |
| 1,600 | 18 | 3.4 |

- **Cap the pieces.** `debris_pool.gd` (`DebrisPool`) makes `capacity` bodies (64) once; `spawn(mesh, shape, at,
  velocity)` reuses a free one or the oldest in use, so 20 spawns into 8 pieces kept 8 and recycled 12; each lives
  `lifetime` (8 s), shrinking its mesh over the last `shrink` (0.5 s), then is frozen, hidden and taken off every layer.
  `shatter(whole, pieces_scene, from, speed)` hides the whole object and throws each cell outwards (8 cells at 4 m/s
  landed and lay on the floor). Convex shapes are made once per mesh and size. A scale on the whole object goes to the
  pieces' meshes and shapes, never their bodies (the physics server puts a scaled body back to scale 1): cells of a box
  scaled 2 came out 1 m and rested at 0.5 m.
- Its cost: `bench -Sweep debris=100,400,1600`, with `-Expect monitor:debris/capacity=sweep` (the pool's own size, so a
  run that ignored the flag fails), on `tests/physics/debris_field.tscn` (a steady rain of pieces living
  2 s), on the kit's machine with software rendering: frames of 12.6 ms at 100 pieces with either engine, and at
  1,600 82 ms under GodotPhysics against 43 ms under Jolt. Run the sweep on the game's own scene and keep the cap where
  p99 fits.
- Thousands of tiny bits (gravel, sparks, glass): GPU particles with collision (godot-shaders-vfx, particles.md), not
  bodies. They cannot push anything.
- Debris on its own layer (the pool's `collision_layer` 4, mask 1) lands on the world and passes through other debris:
  two pieces dropped one on the other both came to rest on the floor.
- `doctor` notes (INFO) a script that creates `RigidBody3D` nodes at runtime and never frees them: made more than once,
  an uncapped pile.

## 5. Soft bodies (`SoftBody3D`)

Cloth, flags and jelly. A 2 m cloth falling on the floor, milliseconds per tick on the kit's machine (the test holds
Jolt to under half of GodotPhysics at 64 x 64):

| Quads | GodotPhysics | Jolt |
|---|---|---|
| 16 x 16 | under 2 | under 2 |
| 64 x 64 | 4.7 | 1.2 |

Keep cloth coarse (a few hundred points) and pin it (`pinned_points`); a cape or flag on a character is cheaper as a
bone chain or a vertex shader. Not every effect needs a body: a flag that only waves is a shader (godot-shaders-vfx).

## 6. Impact effects as one table

`impacts.gd` (`Impacts`): `hit(collider, point, normal)` finds the surface with `Footsteps.surface_of` from the
audio template (`templates/audio/footsteps.gd`, copy it too), so footsteps and hits share one table: a `surface`
metadata on the collider, a GridMap item's name, one of its groups, or its `PhysicsMaterial`'s `resource_name`, else
`"default"`. For that surface it plays `particles[surface]` (a one-shot scene, freed when it finishes), puts down
`decals[surface]` facing out of the surface, and plays `sounds[surface]` at the point. Caps: `max_bursts` 16 (more
are skipped), `max_decals` 32 and `max_voices` 8 (the oldest is reused); 0 turns that kind off. Call it from a ray cast's result or from
`_integrate_forces` contacts. Feel and timing (hit-stop, shake): game-juice skill.

## 7. What Godot 4.8 does not have

- Destruction: section 4's pattern. Fluid, smoke and fire simulation: flipbook particles for most games
  (particles.md); a 2D grid fluid in a compute shader (`RenderingDevice`) only when the game is about it.
- A node-graph VFX editor like Niagara: `ParticleProcessMaterial`, or a particle shader (`shader_type particles`).
- Physics state saving or rollback: determinism skill.

## 8. Prove it

- `bench -Sweep <your flag>=... -Expect monitor:<name>=sweep` (a monitor that reads what was spawned)
  over the bodies the game spawns at its worst (debris, ragdolls, projectiles), under the
  engine the game ships with; read `systemsMs.physicsTick` and the frame p99.
- A test that drops, drives or shatters with `--fixed-fps 60` and checks where things end up, as
  `tests/physics/physics.gd` does; run it under both engines if the setting may change.
