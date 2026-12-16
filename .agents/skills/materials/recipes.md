# Material recipes

Spatial shaders for what StandardMaterial3D cannot do (SKILL.md section 5). Every block compiles in Godot 4.8
(`tests/Test-SkillShaders.ps1`) and is drawn under the Compatibility renderer filling a 1280x720 view
(`tests/Test-MaterialRecipes.ps1`, which also measures the cost column). Cost is the frame time against a
StandardMaterial3D with albedo, normal and roughness textures on the same view, measured on Mesa's software
renderer (llvmpipe, 27 ms a frame for the baseline; two runs agreed within 0.1x): it ranks the recipes against each other,
it is not a GPU figure. Below 1x: the recipe does less than the full StandardMaterial3D shader. Profile on the target with `bench`.

Shared conventions: `uv_scale` tiles the textures; colour textures are `source_color`, normal maps `hint_normal`
(OpenGL, green up; import a DirectX map with `process/normal_map_invert_y=true`); masks come from vertex colour red so
the level's mesh paints them. In `fragment()` the normal and position are in view space: `INV_VIEW_MATRIX` takes them
to the world.

## Height blend of two layers

Cost: 1.1x. Stone showing through moss, sand between cobbles: where the mask is between the layers, the higher
one by its own height map wins, so the edge follows the stones instead of a smooth fade.

```glsl
shader_type spatial;

uniform sampler2D albedo_a : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_a : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D height_a : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform sampler2D albedo_b : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_b : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D height_b : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform float roughness_a : hint_range(0.0, 1.0) = 0.9;
uniform float roughness_b : hint_range(0.0, 1.0) = 0.7;
uniform float blend_depth : hint_range(0.01, 1.0) = 0.2;
uniform vec2 uv_scale = vec2(4.0);

void fragment() {
	vec2 uv = UV * uv_scale;
	float mask = COLOR.r;
	float ha = texture(height_a, uv).r + (1.0 - mask);
	float hb = texture(height_b, uv).r + mask;
	float top = max(ha, hb) - blend_depth;
	float wa = max(ha - top, 0.0);
	float wb = max(hb - top, 0.0);
	float t = wb / (wa + wb);
	ALBEDO = mix(texture(albedo_a, uv).rgb, texture(albedo_b, uv).rgb, t);
	NORMAL_MAP = mix(texture(normal_a, uv).rgb, texture(normal_b, uv).rgb, t);
	ROUGHNESS = mix(roughness_a, roughness_b, t);
}
```

## Anti-tiling

Cost: 1.6x. A large ground plane without a visible repeat: a low-frequency noise picks one of eight offsets per
area and blends two of them (Inigo Quilez, "Texture repetition", technique 3). Give `variation` a NoiseTexture2D
(seamless, frequency about 0.01); without one it draws nearly the plain texture. `textureGrad` keeps the mipmaps of the
unshifted UV, so the seams between offsets do not sparkle.

```glsl
shader_type spatial;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D variation : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform float roughness : hint_range(0.0, 1.0) = 0.85;
uniform vec2 uv_scale = vec2(8.0);

void fragment() {
	vec2 uv = UV * uv_scale;
	float k = texture(variation, uv * 0.05).r * 8.0;
	float ia = floor(k);
	float f = fract(k);
	vec2 offset_a = sin(vec2(3.0, 7.0) * ia);
	vec2 offset_b = sin(vec2(3.0, 7.0) * (ia + 1.0));
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	vec3 col_a = textureGrad(albedo_tex, uv + offset_a, dx, dy).rgb;
	vec3 col_b = textureGrad(albedo_tex, uv + offset_b, dx, dy).rgb;
	vec3 diff = col_a - col_b;
	float t = smoothstep(0.2, 0.8, f - 0.1 * (diff.r + diff.g + diff.b));
	ALBEDO = mix(col_a, col_b, t);
	NORMAL_MAP = mix(textureGrad(normal_tex, uv + offset_a, dx, dy).rgb, textureGrad(normal_tex, uv + offset_b, dx, dy).rgb, t);
	ROUGHNESS = roughness;
}
```

## Edge wear and grime

Cost: 1.0x. Painted metal worn to bare metal on its edges, dirt in its cavities. Both need maps baked from the
high-poly model (Blender: bake Pointiness or a curvature map; ambient occlusion): `convexity` 0 flat to 1 sharp edge,
`occlusion` 1 open to 0 closed. A noise breaks the wear up so it is not an even line.

```glsl
shader_type spatial;

uniform sampler2D paint_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D convexity : hint_default_black, filter_linear_mipmap;
uniform sampler2D occlusion : hint_default_white, filter_linear_mipmap;
uniform sampler2D breakup : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec3 metal_colour : source_color = vec3(0.75, 0.74, 0.73);
uniform vec3 grime_colour : source_color = vec3(0.16, 0.13, 0.1);
uniform float wear : hint_range(0.0, 1.0) = 0.4;
uniform float grime : hint_range(0.0, 1.0) = 0.5;
uniform float paint_roughness : hint_range(0.0, 1.0) = 0.55;

void fragment() {
	float noise = texture(breakup, UV * 3.0).r;
	float edge = texture(convexity, UV).r + (noise - 0.5) * 0.4;
	float worn = smoothstep(1.0 - wear, 1.05 - wear, edge);
	float cavity = (1.0 - texture(occlusion, UV).r) * grime * noise;
	vec3 albedo = mix(texture(paint_albedo, UV).rgb, metal_colour, worn);
	ALBEDO = mix(albedo, grime_colour, clamp(cavity * 2.0, 0.0, 1.0));
	METALLIC = worn * (1.0 - cavity);
	ROUGHNESS = mix(mix(paint_roughness, 0.35, worn), 0.95, cavity);
	NORMAL_MAP = texture(normal_tex, UV).rgb;
}
```

## Wetness and puddles

Cost: 0.9x. Rain on stone (Sébastien Lagarde, "Water drop" series, 2012-2013): a wet porous surface is darker and
smoother; water collects where the height map is low on surfaces facing up, and a puddle is flat and nearly mirror-like.
Drive `wetness` from the weather (a global uniform suits many materials).

```glsl
shader_type spatial;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D height_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float wetness : hint_range(0.0, 1.0) = 0.0;
uniform float porosity : hint_range(0.0, 1.0) = 0.6;
uniform float puddle_level : hint_range(0.0, 1.0) = 0.3;
uniform float dry_roughness : hint_range(0.0, 1.0) = 0.85;
uniform vec2 uv_scale = vec2(4.0);

void fragment() {
	vec2 uv = UV * uv_scale;
	vec3 world_normal = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float facing_up = smoothstep(0.7, 0.95, world_normal.y);
	float low = 1.0 - smoothstep(puddle_level - 0.05, puddle_level + 0.05, texture(height_tex, uv).r);
	float puddle = facing_up * low * smoothstep(0.3, 1.0, wetness);
	float damp = max(wetness, puddle);
	ALBEDO = texture(albedo_tex, uv).rgb * mix(1.0, 1.0 - 0.5 * porosity, damp);
	ROUGHNESS = mix(mix(dry_roughness, 0.25, damp), 0.03, puddle);
	NORMAL_MAP = mix(texture(normal_tex, uv).rgb, vec3(0.5, 0.5, 1.0), puddle);
}
```

## Snow and moss by world up

Cost: 0.9x. Snow settles, and moss grows, on the faces that point up, whatever the rotation of the rock. Lower
`coverage` for less; `softness` widens the edge. For moss use a green albedo and a higher roughness.

```glsl
shader_type spatial;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D cover_albedo : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D breakup : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float coverage : hint_range(0.0, 1.0) = 0.5;
uniform float softness : hint_range(0.01, 0.5) = 0.1;
uniform float roughness : hint_range(0.0, 1.0) = 0.85;
uniform float cover_roughness : hint_range(0.0, 1.0) = 0.6;
uniform vec2 uv_scale = vec2(2.0);

void fragment() {
	vec2 uv = UV * uv_scale;
	vec3 world_normal = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float threshold = 1.0 - coverage + (texture(breakup, uv).r - 0.5) * 0.3;
	float cover = smoothstep(threshold - softness, threshold + softness, world_normal.y);
	ALBEDO = mix(texture(albedo_tex, uv).rgb, texture(cover_albedo, uv).rgb * 0.93, cover);
	ROUGHNESS = mix(roughness, cover_roughness, cover);
	NORMAL_MAP = mix(texture(normal_tex, uv).rgb, vec3(0.5, 0.5, 1.0), cover * 0.8);
}
```

## Thin-film iridescence

Cost: 0.7x. Oil on water, a soap bubble, a beetle's shell: the colour shifts with the viewing angle. A cosine
palette stands in for the interference spectrum (not physically exact, but it moves the right way: thicker film and
grazing angles shift the hue). On a beetle keep it metallic; on oil, a thin layer over a dark albedo.

```glsl
shader_type spatial;

uniform vec3 base_colour : source_color = vec3(0.05, 0.05, 0.05);
uniform float thickness : hint_range(0.0, 4.0) = 1.5;
uniform float strength : hint_range(0.0, 1.0) = 1.0;
uniform float roughness : hint_range(0.0, 1.0) = 0.15;

void fragment() {
	float grazing = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float phase = thickness * (1.0 + grazing);
	vec3 film = 0.5 + 0.5 * cos(6.28318 * (phase + vec3(0.0, 0.33, 0.67)));
	ALBEDO = mix(base_colour, film, strength);
	METALLIC = strength;
	ROUGHNESS = roughness;
}
```

## Procedural tiles

Cost: 0.7x. Bricks or floor tiles with no texture: a running bond, a little colour per tile, bevelled edges and
rough grout. The normal comes from the bevel's slope, so light catches the edges.

```glsl
shader_type spatial;

uniform vec2 tiles = vec2(4.0, 8.0);
uniform vec3 tile_colour : source_color = vec3(0.55, 0.34, 0.27);
uniform vec3 grout_colour : source_color = vec3(0.62, 0.6, 0.56);
uniform float grout_width : hint_range(0.0, 0.2) = 0.04;
uniform float bevel : hint_range(0.001, 0.2) = 0.05;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float tile_height(vec2 p) {
	p.x += 0.5 * mod(floor(p.y), 2.0);
	vec2 f = fract(p);
	// In units of a tile's height, so the joints are as wide across as along.
	float edge = min(min(f.x, 1.0 - f.x) * tiles.y / tiles.x, min(f.y, 1.0 - f.y));
	return smoothstep(grout_width, grout_width + bevel, edge);
}

void fragment() {
	vec2 p = UV * tiles;
	vec2 row = p;
	row.x += 0.5 * mod(floor(p.y), 2.0);
	float h = tile_height(p);
	float shade = 0.85 + 0.3 * hash(floor(row));
	ALBEDO = mix(grout_colour, tile_colour * shade, h);
	ROUGHNESS = mix(0.95, 0.7, h);
	// Slopes over equal steps in UV, so both directions catch the light alike.
	float e = 0.0005;
	float dx = tile_height(p + vec2(e * tiles.x, 0.0)) - h;
	float dy = tile_height(p + vec2(0.0, e * tiles.y)) - h;
	NORMAL_MAP = normalize(vec3(-dx, dy, e * 8.0 * tiles.y)) * 0.5 + 0.5;
}
```
