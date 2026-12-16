# Shadows, ambient occlusion and reflections

The lighting skill's side file (SKILL.md section 5). The measured rows come from `tests/Test-Shadows.ps1`: a 1 m box on
a plane at 640x360, under Forward+ and Mobile (Vulkan) and Compatibility (OpenGL), on Mesa's software renderer
(versions 25.2 and 26.2 gave the same bias figures). Frame times there are CPU numbers that only rank one choice against another; profile on the target with `bench`.

## 1. Bias: acne and peter-panning

Acne is a surface shadowing itself in stripes; peter-panning is a shadow that has come loose from its caster. Bias trades
one for the other. Godot's defaults: `shadow_bias` 0.1 and `shadow_normal_bias` 2.0 on DirectionalLight3D; OmniLight3D
0.1 and 1.0; SpotLight3D 0.03 and 1.0.

| Bias (`shadow_bias` / `shadow_normal_bias`) | Forward+ and Mobile | Compatibility |
|---|---|---|
| 0 / 0 | acne on 15% of the open ground with the sun 10 degrees up, 84% at 45 degrees | acne on 27% and 42% |
| 0.1 / 2.0 (default) | no acne, whole shadow | no acne, whole shadow |
| 2.0 / 2.0 | the shadow leaves the box's foot; at 45 degrees it is gone | no visible change from the default |
| 0.1 / 15 | no acne, shadow 30% thinner | no acne, shadow 30% thinner |

- Keep the defaults until a scene shows acne. Fix acne with `shadow_normal_bias` first: under Compatibility `shadow_bias`
  barely moves the shadow and the normal bias does the work.
- Raise either one only until the acne goes. A high normal bias thins shadows and opens gaps where thin walls meet;
  a high `shadow_bias` makes objects float. Fix leaks with thicker geometry, not bias (SKILL.md section 2).
- Acne that comes and goes with the camera is a shadow map spread too thin: shorten the shadow distance (section 2).

## 2. The sun's shadow map

- `directional_shadow_max_distance` (100 m): how far shadows reach. Lower it to what the player sees; the same map then
  covers less ground and every shadow is sharper.
- `directional_shadow_mode`: PSSM 4 splits by default; 2 splits or Orthogonal render fewer views.
  `directional_shadow_split_1` to `_3` (0.1, 0.2, 0.5 of the distance) place the splits; `directional_shadow_blend_splits`
  hides the seam between them at some cost; `directional_shadow_fade_start` (0.8) fades the far end.
- The map is `rendering/lights_and_shadows/directional_shadow/size`, 4096 (2048 on Android and iOS, through the `.mobile`
  feature override). Omni and Spot shadows share `positional_shadow/atlas_size`, 4096 (2048 on Android and iOS).
- Turn shadows off on fill lights and on small lights far from the player; each shadowed Omni light renders its
  surroundings into the atlas.

## 3. Soft shadows

- `soft_shadow_filter_quality` (directional and positional, in the project settings): Soft Low by default, Hard on
  Android and iOS (the `.mobile` override, whatever the renderer). Each step up samples more.
- `light_angular_distance` (sun) and `light_size` (Omni, Spot) widen the penumbra with distance from the caster (PCSS);
  SKILL.md section 5 says where each renderer draws them. `shadow_blur` softens all of a light's shadows evenly.
- `shadow_opacity` below 1 lets light through a shadow: a cheap stand-in for translucent leaves or cloth.

## 4. Contact shadows

`rendering/lights_and_shadows/contact_shadow/enabled` adds short screen-space shadows where objects meet the ground,
for a DirectionalLight3D with shadows on and `shadow_contact_shadows_allow` (on by default). Godot's documentation says:
Forward+ only; only what is on screen casts them; `shadow_length` (Short, Medium, Long) depends on the render resolution.
`doctor` warns when a renderer the game ships on does not draw them. They were not measured here: on Mesa's software
renderer their compute pipeline fails to build.

## 5. Ambient occlusion

- **SSAO** (`Environment.ssao_enabled`): Forward+ and Compatibility draw it, Mobile does not (measured; `doctor` notes it
  for a Mobile target). Defaults: `ssao_radius` 1 m, `ssao_intensity` 2, `ssao_power` 1.5. `ssao_light_affect` 0 darkens
  ambient light only; raise it toward 1 to darken direct light too (less physical, more contrast).
- **SSIL** adds bounced light from what is on screen: Forward+ only (SKILL.md section 1).
- **Baked:** LightmapGI darkens corners as it bakes, and a material's `ao_texture` with `ao_enabled` darkens its own
  creases on every renderer; `ao_light_affect` (0) does for that map what `ssao_light_affect` does for SSAO.
- **Specular occlusion** (`rendering/reflections/specular_occlusion/enabled`, on): Godot's reference says it reduces
  reflections based on ambient light, so a dark corner does not shine with the sky.

## 6. Reflections

Pick from the top down; each step costs more or reaches fewer renderers.

1. **The sky** reflects on everything with `reflected_light_source` Background or Sky.
2. **ReflectionProbe**, every renderer. `update_mode` Once (default) renders its six views when it appears; Always renders
   them every frame. Measured: one probe updated Once cost 1.1x the frame with no probe, Always about 3x under Forward+
   and Mobile and 2x under Compatibility (Mesa 25.2 and 26.2 agreed within 0.3x). Godot's reference says to keep at most one Always probe in a scene, and `doctor` warns
   past that. Indoors, turn on `box_projection` (reflections line up with the room's walls) and `interior` (no sky
   inside). The project's `reflection_atlas/reflection_size` (256, 128 on Android and iOS) sets each probe's sharpness.
3. **SSR** (`Environment.ssr_enabled`): Forward+ only (measured). It reflects only what is on screen: things behind the
   camera or off the edge are missing, and the reflection fades out at the screen's border (`ssr_fade_in`, `ssr_fade_out`).
4. **Planar reflection** (a flat floor, a lake, a mirror), every renderer: the kit's template in
   `ci/godot/templates/reflection/` (`planar_reflection.gd` and its C# twin `PlanarReflection.cs`, with
   `planar_reflection.gdshader`). It renders the scene a second time from a camera mirrored in the plane and draws
   that picture on the plane. Copy the script in the game's language (the `.gd` or the `.cs`, not both: each declares
   the class `PlanarReflection`) and the shader into the game, give the reflecting mesh a ShaderMaterial with the
   shader, put that mesh on a render layer of its own, and add a PlanarReflection node with `mirror` set to the mesh and
   `reflect_layers` leaving that layer out. `resolution_scale` (0.5) renders a quarter of the pixels; `reflectivity` and
   `fresnel_strength` on the material set how much is mirror. The mirrored camera copies the main camera's lens
   (perspective or orthogonal, offsets) and draws with a copy of its Environment, refreshed every frame so a time of
   day reaches it, but with linear tonemapping, no glow and (Forward+, Mobile) no exposure, since the main camera grades
   and exposes the reflection again. `tests/Test-Shadows.ps1` checks the mirror image lands under each box, on the
   correct side, and is exposed once, under all three renderers. Limits: one horizontal plane per node, no oblique near
   plane (keep geometry under the plane out of `reflect_layers`, or it shows in the reflection), depth of field is not
   copied, and the cost of a second render of everything on `reflect_layers`.
- **Screen-space roughness limiter** (`rendering/anti_aliasing/screen_space_roughness_limiter`, on; Forward+ and Mobile, not Compatibility): roughens
  surfaces whose normals change fast across a pixel, which removes specular sparkle on bumpy or distant glossy surfaces.

## 7. Shadows without a shadow map

A blob shadow is a Decal (or a quad with a soft dark texture) under a character, projected straight down. It costs almost
nothing, reads well from a top-down or isometric camera, and grounds characters in a Mobile or Compatibility game whose
lights cast no shadows. Fade it with the character's height above the ground.

## 8. Not in Godot 4.8

| Asked for | Godot instead |
|---|---|
| Virtual shadow maps | PSSM splits with a shorter `directional_shadow_max_distance` |
| Distance-field shadows or AO | shadow maps; SSAO; AO baked into LightmapGI or `ao_texture` |
| HBAO+, GTAO, ray-traced AO | the Environment's SSAO |
| Ray-traced shadows | shadow maps with soft filtering and PCSS (section 3) |
| Ray-traced reflections, Hi-Z or stochastic SSR | ReflectionProbe, SSR, the planar reflection template |
| Capsule shadows | a blob shadow (section 7) |

## 9. Check it

1. `doctor`: no warning about SSR, contact shadows or SSAO on a renderer the game ships on, and at most one Always probe
   per scene.
2. Grading rows in `docs/STYLE.md` hold the choices (`look` skill, section 2): `Light3D.shadow_normal_bias`,
   `DirectionalLight3D.directional_shadow_max_distance`, `Environment.ssao_intensity`, `ReflectionProbe.update_mode`
   (`once (fast)` or `always (slow)`, as `shot` records them), and project rows such as
   `Project.directional_soft_shadow_quality` (`soft low (fast)` and so on), `Project.contact_shadow`,
   `Project.directional_shadow_size` and `Project.reflection_atlas_size`.
3. `shot` the scene with the sun low: acne shows first at grazing light.
