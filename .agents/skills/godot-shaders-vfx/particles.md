# Particles: flipbooks, soft particles, collision, attractors, decals and impacts (Godot 4.8)

Measured by `tests/Test-Physics.ps1` (`tests/physics/particles.gd`) under Forward+ and Mobile (Mesa's lavapipe) and
Compatibility, in 640 x 360 frames. GPU or CPU particles, bursts, sub-emitters, trails, culling and cost: SKILL.md
section 4. Rigid-body debris, destruction and the impact table: the physics skill.

## 1. Flipbooks (sprite sheets)

A texture of frames in a grid, one frame per particle at a time:

- On the draw pass's material: `billboard_mode` Particle Billboard (`BILLBOARD_PARTICLES`), and
  `particles_anim_h_frames` / `particles_anim_v_frames` set to the grid (both 1 by default); `particles_anim_loop` to
  cycle. On the `ParticleProcessMaterial` (or `CPUParticles3D`): `anim_speed_min/max` (whole runs through the frames
  over a particle's life; 0 by default, a still frame) and `anim_offset_min/max` (the starting frame, 0 to 1; a range
  gives each particle its own, so a burst of debris shows several sprites from one sheet).
- A sheet of two frames, red then green: `anim_offset` 0 showed only red, 0.75 only green, on GPU and CPU particles
  and all three renderers. **A plain billboard** (`BILLBOARD_ENABLED`) with the frames set, or Particle Billboard
  without them, drew the whole sheet (half red, half green): the frames need both.
- Fire, smoke and explosions for most games are flipbooks: a sheet rendered from a simulation (EmberGen, Blender) or
  painted. Godot 4.8 simulates no fluid, smoke or fire; a 2D grid fluid in a compute shader is for a game about it.

## 2. Soft particles (proximity fade)

Smoke cards and glows cut a hard line where they meet the ground or a wall. `proximity_fade_enabled` on the
material (off by default) fades a surface where it nears what is behind it, over `proximity_fade_distance` (1 m by
default). A white transparent quad standing in a dark floor, fade distance 0.5 m:

| Brightness just above the floor (5 cm) | Forward+, Mobile | Compatibility |
|---|---|---|
| Without proximity fade | 1.0 | 1.0 |
| With it | 0.49 | 0.26 |

0.8 m up it stayed 1.0. It needs a transparent material, so it adds to overdraw like any smoke card.

## 3. GPU particle collision and attractors

`GPUParticles3D` cannot see physics bodies. They collide with `GPUParticlesCollision*3D` nodes (box, sphere, a height
field for terrain, an SDF baked from meshes) and are pulled by `GPUParticlesAttractor*3D` nodes (box, sphere, a vector
field). The SDF collider and the vector field attractor work on Forward+ and Mobile only: on Compatibility particles
ignored both, with a warning in the log. Set the
`ParticleProcessMaterial`'s `collision_mode` (Rigid, or Hide On Contact; Disabled by default); `CPUParticles3D` has no
collision.

- 200 particles falling from 2 m for 1.5 s: with no collider every one fell through the floor line; over a
  `GPUParticlesCollisionBox3D` none did, in all three renderers, Compatibility included. Rain, sparks, gravel and glass
  that land are particles over a box or height field collider, not bodies.
- 200 still particles spread over a 3 m box with a `GPUParticlesAttractorSphere3D` (radius 4, `strength` 30) at the
  middle: after 1.5 s their mean distance from it had about halved, in all three renderers. Attractors for magic,
  vortices and pickups drawn to the player.

## 4. Decals

`Decal` projects a texture along its -Y axis onto whatever is inside its box (`size`, 2 x 2 x 2 m by default; the
middle number is the depth it reaches). A red decal on a white floor drew red in all three renderers, Compatibility
included. Bullet holes and scorch marks: the physics skill's `impacts.gd` faces each decal out of the surface it hit and
keeps `max_decals` (32), reusing the oldest.

## 5. Impact effects

One table for every hit: surface to particles, decal and sound, the same surface names footsteps use
(`Footsteps.surface_of`). The physics skill, section 6, and `templates/physics/impacts.gd`; aim a burst's
`ParticleProcessMaterial.direction` at (0, 1, 0), out of the surface (the default, (1, 0, 0), sprays sideways). Shock
waves are a screen-space distortion: start from post-processing.md's lens distortion row.

## 6. Not in Godot 4.8

- A node-graph VFX editor (Niagara, VFX Graph): `ParticleProcessMaterial`, or a particle shader (`shader_type
  particles`) for motion it cannot do.
- Particles that push rigid bodies, or bodies that collide with particles: neither engine sees GPU particles.
