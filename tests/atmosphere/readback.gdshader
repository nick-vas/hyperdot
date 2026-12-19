// Writes the GPU's wind and cloud cover over a patch of ground into the picture, for atmosphere.gd to compare with the
// CPU twins: red the wind's speed / 40 m/s, green the cloud cover, blue the gust.
shader_type canvas_item;

#include "res://wind.gdshaderinc"
#include "res://clouds.gdshaderinc"

uniform vec2 extent = vec2(512.0, 288.0);

void fragment() {
	vec3 p = vec3((UV.x - 0.5) * extent.x, 0.0, (UV.y - 0.5) * extent.y);
	COLOR = vec4(length(wind_at(p)) / 40.0, cloud_cover(p.xz), wind_gust(p), 1.0);
}
