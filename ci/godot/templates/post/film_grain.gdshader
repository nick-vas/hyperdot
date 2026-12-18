// Film grain (#414): noise over the picture, strongest in the mid-tones as on film, changing a fixed number of times a
// second. Godot has no grain setting. Copied from the kit's templates/post; tests/Test-PostProcessing.ps1 draws it under
// Forward+, Mobile and Compatibility. Put it on a ColorRect covering the screen in a CanvasLayer of its own, as the vignette
// (two screen shaders in one layer: only the last shows).
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
// The grain's standard deviation on a mid-grey pixel, in displayed value (0 to 1): 0.04 is about 10 steps of 255.
uniform float amount : hint_range(0.0, 0.3) = 0.04;
// How much less grain the blacks and whites get: 0 the same everywhere, 1 none at pure black and white.
uniform float midtone_response : hint_range(0.0, 1.0) = 0.6;
// Grain size in screen pixels: 1 at 1080p; 2 at 4K keeps it the same size on screen.
uniform float size : hint_range(1.0, 8.0) = 1.0;
// New grain this many times a second (film runs at 24). 0 holds it still, which reads as dirt on the lens.
uniform float rate : hint_range(0.0, 60.0) = 24.0;

// A hash with no sine (Dave Hoskins, MIT): uniform in [0, 1) and the same on every GPU.
float hash(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

void fragment() {
	vec3 c = textureLod(screen_tex, SCREEN_UV, 0.0).rgb;
	float frame = rate > 0.0 ? floor(TIME * rate) : 0.0;
	// Uniform noise of mean 0 and standard deviation 1 (a uniform spread has deviation width / sqrt(12)).
	float n = (hash(vec3(floor(FRAGCOORD.xy / size), mod(frame, 4096.0))) - 0.5) * 3.4641;
	float luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
	float weight = mix(1.0, 4.0 * luma * (1.0 - luma), midtone_response);
	COLOR = vec4(c + n * amount * weight, 1.0);
}
