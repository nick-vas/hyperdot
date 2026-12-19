// A rock, root or wall that grows out of the ground (#413): its base takes the terrain's own colour at that world
// point (terrain.gdshaderinc, the same textures as the terrain's material) and fades to its own texture above, so no
// hard line shows where it meets the ground. .agents/skills/godot-shaders-vfx/foliage.md.
shader_type spatial;

#include "terrain.gdshaderinc"

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap, hint_default_white;
uniform vec4 albedo : source_color = vec4(1.0);
uniform float roughness : hint_range(0.0, 1.0) = 0.8;
// Metres above the rock's origin (model it standing on y = 0) over which the ground fades out.
uniform float blend_height = 0.4;

varying vec3 world_position;
varying float base_height;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	base_height = MODEL_MATRIX[3].y;
}

void fragment() {
	vec3 own = texture(albedo_texture, UV).rgb * albedo.rgb;
	float ground = 1.0 - smoothstep(0.0, max(blend_height, 0.001), world_position.y - base_height);
	ALBEDO = mix(own, terrain_albedo(world_position.xz), ground);
	ROUGHNESS = roughness;
}
