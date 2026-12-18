// Gerstner waves (#412), shared by water.gdshader and any shader that must move with the water (a floating decal, a test).
// water_waves.gd and WaterWaves.cs compute the same on the CPU, for buoyancy and "is the camera under water": change the
// formula in all three or the picture and the physics part.
//
// Each wave is a vec4: direction x and z (normalised here), steepness (0 to 1; keep the waves' sum under 1 or the crests
// loop over themselves) and wavelength in metres. A wave travels at sqrt(g / k), as deep-water waves do.
// wave_time is set from the CPU each frame (WaterWaves does it), not TIME: TIME counts from the engine's start and wraps
// at 3600 s (rendering/limits/time/time_rollover_secs), and the CPU cannot read it, so the two would drift apart.

uniform vec4 wave_a = vec4(1.0, 0.0, 0.25, 8.0);
uniform vec4 wave_b = vec4(0.6, 0.8, 0.2, 5.0);
uniform vec4 wave_c = vec4(-0.4, 0.9, 0.15, 3.0);
uniform float wave_time = 0.0;

const float WAVE_GRAVITY = 9.81;

// Adds one wave's displacement of the rest point p (world x, z) at time t, and its slopes to tangent and binormal.
vec3 gerstner_wave(vec4 wave, vec2 p, float t, inout vec3 tangent, inout vec3 binormal) {
	float k = 2.0 * PI / wave.w;
	vec2 d = normalize(wave.xy);
	float f = k * (dot(d, p) - sqrt(WAVE_GRAVITY / k) * t);
	float a = wave.z / k;
	float s = sin(f);
	float c = cos(f);
	tangent += vec3(-d.x * d.x * wave.z * s, d.x * wave.z * c, -d.x * d.y * wave.z * s);
	binormal += vec3(-d.x * d.y * wave.z * s, d.y * wave.z * c, -d.y * d.y * wave.z * s);
	return vec3(d.x * a * c, a * s, d.y * a * c);
}

// The displacement of the rest point p, and the surface normal there.
vec3 water_displacement(vec2 p, out vec3 normal) {
	vec3 tangent = vec3(1.0, 0.0, 0.0);
	vec3 binormal = vec3(0.0, 0.0, 1.0);
	vec3 offset = gerstner_wave(wave_a, p, wave_time, tangent, binormal);
	offset += gerstner_wave(wave_b, p, wave_time, tangent, binormal);
	offset += gerstner_wave(wave_c, p, wave_time, tangent, binormal);
	normal = normalize(cross(binormal, tangent));
	return offset;
}
