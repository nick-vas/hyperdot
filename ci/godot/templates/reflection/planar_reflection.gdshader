// Planar reflection (#408): the picture PlanarReflection's mirrored camera renders, sampled at this pixel's place on the
// screen. The mirrored picture is flipped left to right, so x is flipped back. Copied from the kit's templates/reflection;
// tests/Test-Shadows.ps1 draws it under Forward+, Mobile and Compatibility.
shader_type spatial;

uniform sampler2D reflection : source_color, filter_linear, repeat_disable;
uniform vec3 base_color : source_color = vec3(0.3, 0.3, 0.32);
// How much of the floor is mirror, at a grazing angle.
uniform float reflectivity : hint_range(0.0, 1.0) = 0.6;
// 0: the same mirror at every angle. 1: little looking straight down, full at grazing angles (Fresnel).
uniform float fresnel_strength : hint_range(0.0, 1.0) = 1.0;
uniform float roughness : hint_range(0.0, 1.0) = 0.2;

void fragment() {
	vec2 uv = vec2(1.0 - SCREEN_UV.x, SCREEN_UV.y);
	vec3 mirrored = texture(reflection, uv).rgb;
	float fresnel = mix(0.2, 1.0, pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0));
	float k = reflectivity * mix(1.0, fresnel, fresnel_strength);
	// The mirrored picture is already lit: it goes in as emission, not albedo, or it is lit twice.
	ALBEDO = base_color * (1.0 - k);
	EMISSION = mirrored * k;
	ROUGHNESS = roughness;
}
