// Terrain layers (#413): four ground layers painted by a splat map (red layer 0, green 1, blue 2, alpha 3) and blended
// by height, so grass grows between stones instead of fading over them. Included by terrain.gdshader and by
// rock_blend.gdshader, so a rock's base takes the very ground it stands on. Give both materials the same textures.
// .agents/skills/godot-shaders-vfx/foliage.md; tests/Test-Foliage.ps1 measures it.
//
// Each layer's texture holds its colour in rgb and its height in alpha (0 low, 1 high: stones high, sand and mud low).

uniform sampler2D layer_0 : source_color, filter_linear_mipmap, repeat_enable, hint_default_white;
uniform sampler2D layer_1 : source_color, filter_linear_mipmap, repeat_enable, hint_default_white;
uniform sampler2D layer_2 : source_color, filter_linear_mipmap, repeat_enable, hint_default_white;
uniform sampler2D layer_3 : source_color, filter_linear_mipmap, repeat_enable, hint_default_white;
// The splat map over the terrain: x, y the world x, z of its corner, z, w its size in metres.
uniform sampler2D splat : filter_linear, hint_default_black;
uniform vec4 splat_area = vec4(-64.0, -64.0, 128.0, 128.0);
// How many times a layer's texture repeats per metre.
uniform float layer_scale = 0.25;
// How far below the highest layer another still shows: small for crisp edges between stones, 1 for a plain fade.
uniform float blend_depth : hint_range(0.001, 1.0) = 0.1;

// Each layer's share at a world point (x, z), summing to 1.
vec4 terrain_weights(vec2 world_xz) {
	vec2 uv = world_xz * layer_scale;
	vec4 painted = texture(splat, (world_xz - splat_area.xy) / splat_area.zw);
	vec4 heights = vec4(texture(layer_0, uv).a, texture(layer_1, uv).a, texture(layer_2, uv).a, texture(layer_3, uv).a);
	// A layer the splat map leaves out never shows, however high.
	vec4 h = (heights + painted) * step(vec4(0.001), painted);
	float top = max(max(h.x, h.y), max(h.z, h.w)) - blend_depth;
	vec4 w = max(h - top, vec4(0.0)) * step(vec4(0.001), painted);
	return w / max(dot(w, vec4(1.0)), 0.0001);
}

// The ground's colour at a world point (x, z).
vec3 terrain_albedo(vec2 world_xz) {
	vec2 uv = world_xz * layer_scale;
	vec4 w = terrain_weights(world_xz);
	return texture(layer_0, uv).rgb * w.x + texture(layer_1, uv).rgb * w.y + texture(layer_2, uv).rgb * w.z + texture(layer_3, uv).rgb * w.w;
}
