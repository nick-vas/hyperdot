// The ground (#413): terrain.gdshaderinc's four layers on a mesh or a heightfield, in world space, so neighbouring
// chunks meet without seams. For a terrain add-on, use its own shader instead; this is for a mesh the game builds.
// .agents/skills/godot-shaders-vfx/foliage.md.
shader_type spatial;

#include "terrain.gdshaderinc"

uniform float roughness : hint_range(0.0, 1.0) = 0.9;

varying vec3 world_position;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	ALBEDO = terrain_albedo(world_position.xz);
	ROUGHNESS = roughness;
}
