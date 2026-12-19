// Foliage (#413): grass blades and leaf cards that sway with the one wind, root still; alpha-tested edges smoothed by
// alpha to coverage where MSAA is on; light through the leaves (BACKLIGHT); both faces drawn; and bodies that push
// the blades aside. .agents/skills/godot-shaders-vfx/foliage.md; tests/Test-Foliage.ps1 measures it.
//
// Needs the lighting skill's wind: copy ci/godot/templates/atmosphere/wind.gdshaderinc beside this file and add wind.gd
// (or Wind.cs) as the autoload Wind. Works on a MeshInstance3D and on each instance of a MultiMesh (the root is the
// instance's origin, so model each plant standing on y = 0).
shader_type spatial;
// world_vertex_coords: VERTEX and NORMAL are in world space in vertex(), so the wind and the pushers need no conversion.
render_mode cull_disabled, world_vertex_coords, alpha_to_coverage;

#include "wind.gdshaderinc"

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap, hint_default_white;
uniform vec4 albedo : source_color = vec4(1.0);
// Alpha below this is a hole. With MSAA on, alpha to coverage softens the edge over the samples instead of cutting it.
uniform float alpha_scissor : hint_range(0.0, 1.0) = 0.5;
// Light from behind that shows through the leaf (BACKLIGHT): a thin leaf's colour, darker for thick ones; black for none.
uniform vec3 backlight : source_color = vec3(0.3, 0.4, 0.1);
uniform float roughness : hint_range(0.0, 1.0) = 0.85;
// The plant's height, metres: the sway grows from 0 at the root (y = 0 in the model) to 1 at this height.
uniform float plant_height = 1.0;
// Metres of lean at the top for each metre a second of wind.
uniform float sway = 0.03;
// How the sway grows with height: 1 a straight lean, 2 a stem that bends near the top.
uniform float stiffness = 2.0;
// Off: the sway weight from the height above the root. On: from the vertex colour's red, painted in Blender (0 at the
// trunk and the root, 1 at the leaf tips): branches then move on their own, the way pivot-painter weights do. A
// MultiMesh with use_colors multiplies each instance's colour into COLOR: tint those instances some other way.
uniform bool weight_from_color = false;
// A quick flutter on top of the sway, metres at full weight and 1 m/s of wind.
uniform float flutter = 0.004;
// Up to 8 bodies that push the blades aside: xyz a world position (y the body's feet), w the radius in metres. Set from
// a script each frame (pushers, pusher_count); a blade at a pusher's centre leans push metres at the top, none beyond its
// radius, and none from a body more than twice its radius above or below the root.
uniform vec4 pushers[8];
uniform int pusher_count = 0;
uniform float push = 0.6;

void vertex() {
	vec3 root = MODEL_MATRIX[3].xyz;
	float height = clamp((VERTEX.y - root.y) / max(plant_height, 0.001), 0.0, 1.0);
	float weight = weight_from_color ? COLOR.r : pow(height, stiffness);
	vec3 blow = wind_at(root);
	vec3 offset = blow * sway * weight;
	// The flutter goes back and forth along the wind.
	vec2 along = length(blow.xz) > 0.0001 ? normalize(blow.xz) : vec2(0.0);
	offset.xz += along * sin(wind_time * 9.0 + dot(VERTEX.xz, vec2(3.1, 2.3))) * flutter * length(blow) * weight;
	for (int i = 0; i < min(pusher_count, 8); i++) {
		vec2 away = root.xz - pushers[i].xz;
		float radius = max(pushers[i].w, 0.001);
		float near = 1.0 - smoothstep(0.0, radius, length(away));
		// A body above or below (a bird, a bridge): full within its radius of the root's height, none past twice it.
		near *= 1.0 - smoothstep(radius, 2.0 * radius, abs(root.y - pushers[i].y));
		offset.xz += normalize(away + vec2(0.0001, 0.0)) * push * near * weight;
	}
	// A leaning blade keeps about its length: its top comes down as it leans.
	float lean = length(offset.xz);
	offset.y -= lean * lean / max(2.0 * plant_height, 0.001);
	VERTEX += offset;
}

void fragment() {
	vec4 colour = texture(albedo_texture, UV) * albedo;
	ALBEDO = colour.rgb;
	ALPHA = colour.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_scissor;
	// Alpha to coverage's edge, as StandardMaterial3D's alpha_antialiasing_edge, and the texture's pixels for its width.
	ALPHA_ANTIALIASING_EDGE = 0.3;
	ALPHA_TEXTURE_COORDINATE = UV * vec2(textureSize(albedo_texture, 0));
	BACKLIGHT = backlight;
	ROUGHNESS = roughness;
}
