// A ground material that darkens the sun's light where clouds.gdshaderinc's layer is between it and the sun (#411), so
// the clouds' shadows drift across the land with them. It lights the ground with Lambert's diffuse term itself (a light()
// function replaces Godot's): copy the light() part into a terrain shader, or, to keep Godot's lighting, multiply the
// albedo by cloud_light() with the sun's direction passed as a uniform (that darkens the ambient light too).
shader_type spatial;

#include "wind.gdshaderinc"
#include "clouds.gdshaderinc"

uniform vec3 albedo : source_color = vec3(0.35, 0.45, 0.25);
// How much of the sun a thick cloud takes away: 0.6 leaves 40%.
uniform float cloud_shadow : hint_range(0.0, 1.0) = 0.6;

varying vec3 world_position;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	ALBEDO = albedo;
}

void light() {
	float lit = 1.0;
	if (LIGHT_IS_DIRECTIONAL) {
		vec3 to_sun = normalize((INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
		lit = cloud_light(world_position, to_sun, cloud_shadow);
	}
	DIFFUSE_LIGHT += clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * ATTENUATION * LIGHT_COLOR / PI * lit;
}
