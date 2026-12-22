---
name: materials
description: Use when making or fixing a 3D surface in Godot (a StandardMaterial3D, a normal map, metal, wet or worn stone, snow, moss, decals) or when a surface looks flat, plastic, too dark, too bright or wrong under light.
---

# Materials in Godot 4

A material is right when its numbers are physical and its textures are imported for the slot they fill. Most surfaces
need no shader: StandardMaterial3D does more than agents expect. Write a shader only for what section 5 lists, from
[recipes.md](recipes.md). The `art` runner's `material` and `albedo` rules check what this skill sets
(`${CLAUDE_PLUGIN_ROOT}/docs/art-checks.md`, section 6).

## 1. Values that look real

From [Physically Based](https://physicallybased.info/) (measured, with sources), as sRGB colours:

| Surface | Albedo | Metallic | Roughness |
|---|---|---|---|
| Charcoal, tyre rubber | `#272727`, `#2A2A2A` | 0 | 0.9, 0.7 |
| Brick | `#8C5746` | 0 | 0.9 |
| Grey card (18%) | `#767676` | 0 | 0.9 |
| Sand, concrete | `#B1A784`, `#BDBDBD` | 0 | 0.9, 0.5 |
| Skin, light to dark | `#EDD1C4` to `#553F27` | 0 | 0.5 |
| Snow, office paper | `#EDEDED`, `#E6EBF2` | 0 | 0.5, 0.8 |
| Iron, titanium | `#C0BEBB`, `#B1AAA2` | 1 | per wear |
| Stainless steel, aluminium | `#D6D1CB`, `#F5F6F6` | 1 | per finish |
| Copper, gold, brass | `#F7CFBF`, `#FFE496`, `#F5E4AE` | 1 | per finish |

- **Non-metals** sit between sRGB luminance 39 (charcoal) and 239 (whiteboard). Pure black loses all shading and pure
  white glows under a bright sun; the `albedo` rule reports anything under 30 or over 240.
- **Metallic is 0 or 1.** In between is only for pixels where metal and paint or rust blend, in a metallic texture. A
  constant 0.5 looks like neither. Metals are bright (160 and up): a dark metal is a darker reflection (the environment,
  roughness), never a dark albedo. Metals take their colour from albedo; `metallic_specular` (default 0.5, F0 4%) stays.
- **Roughness carries the look.** Godot's default is 1. Vary it with a texture before adding detail elsewhere: worn
  edges smoother, cavities rougher, water near 0.
- **A stylised game** whose colours are a choice says so with `"checks": { "albedo": false }` in `art.json`.

## 2. What StandardMaterial3D does

Each feature has its own `*_enabled` flag. A texture in a slot whose flag is off is never sampled: the commonest agent
bug, and the `material` rule's first check.

| Need | Set |
|---|---|
| Bumps | `normal_enabled`, `normal_texture`, `normal_scale` |
| Packed occlusion, roughness, metal | ORMMaterial3D `orm_texture` (R occlusion, G roughness, B metallic) |
| Separate maps | `roughness_texture` + `roughness_texture_channel`, `metallic_texture` + channel, `ao_enabled` + `ao_texture` |
| Glow | `emission_enabled`, `emission`, `emission_energy_multiplier`, `emission_texture` |
| Depth without geometry | `heightmap_enabled`, `heightmap_texture`, `heightmap_scale`, `heightmap_deep_parallax` (not with triplanar) |
| No UVs, or world-aligned rock | `uv1_triplanar`, `uv1_world_triplanar`, `uv1_triplanar_sharpness` |
| Close-up detail, tiling breaker | `detail_enabled`, `detail_mask`, `detail_albedo`, `detail_normal`, `detail_uv_layer` |
| Varnish, car paint | `clearcoat_enabled`, `clearcoat`, `clearcoat_roughness` |
| Brushed metal, hair | `anisotropy_enabled`, `anisotropy`, `anisotropy_flowmap` |
| Skin, wax, leaves | `subsurf_scatter_enabled` (Forward+ only), `subsurf_scatter_transmittance_enabled`, `backlight_enabled` |
| Cloth sheen | `rim_enabled`, `rim`, `rim_tint` |
| Glass, water behind | `refraction_enabled`, `refraction_scale`, transparency |
| Soft edge where it meets other geometry (water, fog cards) | `proximity_fade_enabled`, `proximity_fade_distance` |
| Fade near or far from the camera | `distance_fade_mode`, `distance_fade_min_distance`, `distance_fade_max_distance` |
| Outline, see-through-walls | `stencil_mode` outline or x-ray |
| Cel shading | `diffuse_mode` toon, `specular_mode` toon |

Transparency: alpha scissor (leaves, fences; cheapest, shadows work), alpha hash (soft edges without sorting), alpha
(blending: sorting problems, no shadows). Prefer scissor.

## 3. Importing textures for their slot

Godot imports every texture as a 2D image until told otherwise. Its Detect settings act only when the editor sees the
texture assigned in the inspector: a material written as text keeps the 2D defaults (tested on 4.8: running the game or
opening the scene changes nothing). Set these in the `.import` file (or the Import dock) and reimport:

| Slot | Settings |
|---|---|
| Every 3D texture | `mipmaps/generate=true` (without: shimmer at a distance); `compress/mode=2` (VRAM) for size |
| Normal map | `compress/normal_map=1`; a DirectX map (green down, from Substance or Unreal) also `process/normal_map_invert_y=true` |
| Roughness | `roughness/mode` the channel, `roughness/src_normal` the normal map (filters roughness by the normal's mip detail) |
| Albedo, emission | default; never `compress/normal_map=1` (it keeps two channels) |
| Pixel-art 3D | `mipmaps/generate=false` and `texture_filter` 0 (nearest) on the material |

A normal map whose name says `_n` or `_normal` goes in `normal_texture`, never in `albedo_texture`; a height map
(greyscale) goes in `heightmap_texture`, never in `normal_texture`. The `material` rule reads names and PNG pixels for both.
To tell OpenGL from DirectX, light it from above: bumps that look dented are the wrong one.

## 4. Renderers and decals

- **Forward+** does multiscattering; Mobile and Compatibility do single scattering, so rough metals look darker there.
  Judge a metal on the game's own renderer.
- Subsurface scattering is Forward+ only; `vertex_color_is_srgb` works on Forward+ and Mobile only.
- **Decals** (`Decal` node: `texture_albedo`, `texture_normal`, `texture_orm`, `texture_emission`, `albedo_mix`,
  `normal_fade`, `upper_fade`, `lower_fade`, `cull_mask`) project onto whatever is under them. Forward+ has no limit;
  Mobile and Compatibility take 8 per mesh surface. Use them for dirt, cracks, posters and blood, not for detail every
  wall shares (that is the detail layer or a texture).

## 5. When a shader is needed

[recipes.md](recipes.md) has each one as a spatial shader that compiles in 4.8 and was drawn under Compatibility, with
its relative cost:

- two layers blended by height (stone showing through moss, sand between cobbles);
- anti-tiling (large ground surfaces without a visible repeat);
- edge wear from a curvature map, grime in cavities;
- wetness and puddles (darker porous albedo, lower roughness, flat puddles);
- snow and moss by world-up normal;
- thin-film iridescence (oil, soap, beetles);
- a procedural tile pattern with no texture.

Start from the recipe, keep its uniform names, and check it with `pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 test -Runners validate`.
Effects and post-processing are `godot-shaders-vfx`.

## 6. Not in Godot

| Asked for | Do instead |
|---|---|
| Tessellation, displacement on the GPU | A subdivided mesh with `VERTEX` displacement, or `heightmap_texture` (parallax) |
| Micro-displacement, virtual geometry (Nanite) | Baked normal maps, LODs (`asset-pipeline`) |
| Deferred decals in a G-buffer | The `Decal` node (clustered, all renderers) |
| Substance or MaterialX graphs at runtime | Bake to textures; Visual Shader for graph editing |
| Mesh decals | A pattern, not a feature: a mesh just off the surface with alpha, `render_priority` above the base |

## 7. Prove it

1. `pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 test -Runners art`: no `material` or `albedo` finding (exceptions
   in `art.json` name the file and why). A skipped case checked nothing. The check reads materials in `.tscn` and `.tres` and
   the pixels of PNGs: `runnerResults[].notes` names the models, binary files and JPG or WebP textures it did not read, so look at those with `shot`.
2. `shot` of the surface under the game's key light and at a distance: no shimmer, metals bright, nothing pure black.
