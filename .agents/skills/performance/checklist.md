# Performance checklist, Godot 4.7 (performance reference)

Each item names the Godot setting or node that does it (checked headless on 4.7.2). The list follows The Gamedev Guru's
*Performance Optimization Checklist* (Lite v2), keeping the items Godot has; its draw-call targets ("< 100 on mobile,
< 1000 on desktop") are a starting point for a budget, not Godot measurements.

- Cameras draw only what they need: `Camera3D.CullMask` against `VisualInstance3D.Layers`, so a minimap or second
  camera draws only its layers.
- Occlusion culling in interiors: `OccluderInstance3D` does nothing until
  `rendering/occlusion_culling/use_occlusion_culling` is on (default off; `doctor` warns).
- Pause what is off screen: `VisibleOnScreenEnabler2D/3D` stops its target's processing off screen.
- A physics budget: `physics/common/max_physics_steps_per_frame` (default 8) caps the steps one
  frame may catch up on, so a slow frame cannot snowball into ever slower ones.
- Simple colliders: `ConcavePolygonShape3D` (the importer's `-col`) for static level geometry only; moving bodies get
  convex or primitive shapes. Give each kind of body its own `CollisionLayer` and a `CollisionMask` with only the
  pairs that must meet.
- Baked over real-time light: `LightmapGI` with static lights instead of SDFGI or VoxelGI where the scene allows;
  `ReflectionProbe.UpdateModeEnum.Once`, not `Always`.
- Few extra passes: `Material.NextPass` draws the mesh again, and a shader that reads `hint_screen_texture` copies the
  screen (costly on mobile).
- Loading screens: a small scene that stays animated while `ResourceLoader.LoadThreadedRequest` loads the next one and
  `LoadThreadedGetStatus` reports progress. Measure load time too (a test scene and the real one, debug build included).
