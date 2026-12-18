// Water (#412): Gerstner waves, colour by the depth of water behind each pixel, refraction that leaves out what is in
// front of the water, and foam at the shore and on the crests. Put it on a PlaneMesh subdivided to about a tenth of the
// shortest wavelength, with a WaterWaves node (water_waves.gd or WaterWaves.cs) setting wave_time and answering heights
// on the CPU. Forward+, Mobile and Compatibility; reading the screen and depth makes it a transparent-pass material, so
// it neither casts shadows nor writes depth for what is drawn after it. .agents/skills/godot-shaders-vfx/water.md.
shader_type spatial;
render_mode world_vertex_coords, cull_back;

#include "water_waves.gdshaderinc"

uniform sampler2D screen_texture : hint_screen_texture, filter_linear_mipmap;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest;

uniform vec3 shallow_color : source_color = vec3(0.10, 0.55, 0.55);
uniform vec3 deep_color : source_color = vec3(0.01, 0.08, 0.18);
// Metres of water over which the colour goes from shallow to deep (63% of the way at this depth).
uniform float depth_fade : hint_range(0.1, 50.0) = 3.0;
// Metres of water the ground shows through (37% of it is left at this depth).
uniform float clarity : hint_range(0.05, 50.0) = 1.5;
// How far the ground behind is bent, as a fraction of the screen per unit of surface slope (0 on flat water).
uniform float refraction : hint_range(0.0, 0.2) = 0.04;
uniform vec3 foam_color : source_color = vec3(0.95, 0.97, 1.0);
// Metres of water at the shore that foam.
uniform float shore_foam : hint_range(0.0, 3.0) = 0.35;
// Crests foam above this height (metres above the rest level).
uniform float crest_foam_height = 0.45;
uniform float roughness_value : hint_range(0.0, 1.0) = 0.08;

varying float wave_height;
varying vec2 wave_slope;

void vertex() {
	vec3 normal;
	vec3 offset = water_displacement(VERTEX.xz, normal);
	VERTEX += offset;
	NORMAL = normal;
	wave_height = offset.y;
	// The slope, not the view-space normal: flat water seen at an angle must not shift what is behind it.
	wave_slope = normal.xz;
}

// The view-space distance of what the depth buffer holds at uv. Compatibility stores depth as OpenGL does (-1 to 1 in
// clip space, 0 to 1 in the buffer); Forward+ and Mobile store Vulkan's 0 to 1 directly. Using the raw value instead
// ignores the camera's near and far planes: the colour then changes when they do.
float view_depth(vec2 uv, mat4 inv_projection) {
	float raw = texture(depth_texture, uv).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(uv * 2.0 - 1.0, raw * 2.0 - 1.0);
#else
	vec3 ndc = vec3(uv * 2.0 - 1.0, raw);
#endif
	vec4 view = inv_projection * vec4(ndc, 1.0);
	return -view.z / view.w;
}

void fragment() {
	float surface = -VERTEX.z;
	// Refraction: look a little aside along the surface's slope, unless what is there is in front of the water (a pier,
	// the player's legs): then that object would be smeared onto the water around it, so look straight through instead.
	// The slope turned into the camera's frame, so the bend follows the view whichever way the camera faces.
	vec3 view_slope = (VIEW_MATRIX * vec4(wave_slope.x, 0.0, wave_slope.y, 0.0)).xyz;
	vec2 uv = SCREEN_UV + vec2(view_slope.x, -view_slope.y) * refraction;
	float behind = view_depth(uv, INV_PROJECTION_MATRIX);
	if (behind < surface) {
		uv = SCREEN_UV;
		behind = view_depth(uv, INV_PROJECTION_MATRIX);
	}
	float water = max(behind - surface, 0.0);
	// Shore foam from the depth straight behind this pixel, so the foam line does not move with the refraction.
	float straight = max(view_depth(SCREEN_UV, INV_PROJECTION_MATRIX) - surface, 0.0);

	vec3 tint = mix(shallow_color, deep_color, 1.0 - exp(-water / depth_fade));
	float seen = exp(-water / clarity);
	// smoothstep is undefined when its edges meet, so shore_foam 0 is tested for, not passed.
	float shore = shore_foam > 0.0 ? 1.0 - smoothstep(0.0, shore_foam, straight) : 0.0;
	float foam = max(shore, smoothstep(crest_foam_height, crest_foam_height + 0.15, wave_height));

	vec3 ground = texture(screen_texture, uv).rgb;
	// The ground is already lit in the screen texture: it goes to EMISSION, so the water's own lighting does not light it
	// twice. The water's colour and the foam are lit as ALBEDO.
	ALBEDO = mix(tint * (1.0 - seen), foam_color, foam);
	EMISSION = ground * seen * (1.0 - foam);
	ROUGHNESS = mix(roughness_value, 0.9, foam);
	SPECULAR = 0.5;
}
