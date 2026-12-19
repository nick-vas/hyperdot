// A layer of clouds (#411) drawn by clouds_sky.gdshader and casting its shadow through cloud_shadow.gdshader: both read
// the same layer, so a shadow passes under its cloud. clouds.gd and Clouds.cs compute the same cover on the CPU. Include
// wind.gdshaderinc first: the layer drifts with the wind's steady speed.
//   clouds  vec4 (a global uniform, set by clouds.gd): x coverage (0 clear to 1 overcast), y the size of a cloud in
//           metres, z the layer's height in metres, w the softness of the edges (0.05 crisp to 0.5 hazy)
global uniform vec4 clouds;

// A hash on the lattice of the noise, in arithmetic that is the same in float32 on the CPU (no sin of large numbers).
float cloud_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, vec3(p3.y, p3.z, p3.x) + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float cloud_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = cloud_hash(i);
	float b = cloud_hash(i + vec2(1.0, 0.0));
	float c = cloud_hash(i + vec2(0.0, 1.0));
	float d = cloud_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// Four octaves of the noise, 0 to 1.
float cloud_fbm(vec2 p) {
	float sum = 0.0;
	float amplitude = 0.5;
	for (int octave = 0; octave < 4; octave++) {
		sum += amplitude * cloud_noise(p);
		p = p * 2.03 + vec2(17.1, 9.2);
		amplitude *= 0.5;
	}
	return sum / 0.9375;
}

// The cover at a point of the layer (world x, z): 0 clear sky to 1 thick cloud.
float cloud_cover(vec2 xz) {
	vec2 drift = wind.xy * wind.z * wind_time;
	float n = cloud_fbm((xz - drift) / max(clouds.y, 0.001));
	float threshold = 1.0 - clouds.x;
	return smoothstep(threshold - clouds.w * 0.5, threshold + clouds.w * 0.5, n);
}

// How much sunlight reaches a world point through the layer: 1 in the open, 1 - shadow under thick cloud. to_sun is the
// direction toward the sun (world space, unit length).
float cloud_light(vec3 world_pos, vec3 to_sun, float shadow) {
	if (to_sun.y <= 0.001 || world_pos.y >= clouds.z) {
		return 1.0;
	}
	vec2 xz = world_pos.xz + to_sun.xz * ((clouds.z - world_pos.y) / to_sun.y);
	return 1.0 - shadow * cloud_cover(xz);
}
