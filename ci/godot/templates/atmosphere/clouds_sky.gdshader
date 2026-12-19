// A sky with a layer of clouds (#411): a gradient from the horizon up, the sun's disk from the first DirectionalLight3D,
// and clouds.gdshaderinc's layer seen from below. One pass over the sky, so it costs the same on every renderer; Godot
// redraws the sky's radiance (reflections, sky light) when this material or the camera changes, not when the clouds
// global does: give clouds.gd this material as its sky_material to redraw it every frame, at a radiance update a frame.
// Set it as the Sky's sky_material (a ShaderMaterial); add clouds.gd and wind.gd to the scene.
shader_type sky;

#include "wind.gdshaderinc"
#include "clouds.gdshaderinc"

uniform vec3 sky_top : source_color = vec3(0.22, 0.42, 0.78);
uniform vec3 sky_horizon : source_color = vec3(0.66, 0.76, 0.88);
uniform vec3 cloud_lit : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 cloud_shade : source_color = vec3(0.55, 0.6, 0.68);
// Clouds fade out toward the horizon over this much of the view's height (0 to 1), so the layer's far edge is not seen.
uniform float horizon_fade : hint_range(0.0, 0.5) = 0.08;
uniform float sun_size : hint_range(0.0, 0.2) = 0.02;
// Set by clouds.gd every frame when it holds this material, so that Godot redraws the radiance; it changes no pixel.
uniform float refresh = 0.0;

void sky() {
	vec3 colour = mix(sky_horizon, sky_top, clamp(EYEDIR.y * 2.0, 0.0, 1.0));
	float cover = 0.0;
	if (EYEDIR.y > 0.0) {
		vec2 xz = POSITION.xz + EYEDIR.xz * ((clouds.z - POSITION.y) / EYEDIR.y);
		cover = cloud_cover(xz) * smoothstep(0.0, horizon_fade, EYEDIR.y);
		float toward_sun = LIGHT0_ENABLED ? max(dot(EYEDIR, LIGHT0_DIRECTION), 0.0) : 0.0;
		colour = mix(colour, mix(cloud_shade, cloud_lit, 0.5 + 0.5 * toward_sun), cover);
	}
	if (LIGHT0_ENABLED && dot(EYEDIR, LIGHT0_DIRECTION) > cos(sun_size)) {
		colour += LIGHT0_COLOR * LIGHT0_ENERGY * (1.0 - cover);
	}
	COLOR = colour + vec3(refresh * 0.0);
}
