// Sharpening (#414): raises contrast at edges, for a picture softened by TAA, FXAA or a lower 3D scale. Godot's only
// sharpening is fsr_sharpness, which works with FSR. Copied from the kit's templates/post; tests/Test-PostProcessing.ps1
// draws it under Forward+, Mobile and Compatibility. Put it on a ColorRect covering the screen in a CanvasLayer of its own
// under the UI (sharpened text gets halos), above the other screen shaders: two in one layer, only the last shows.
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;
// How much of the difference from the four neighbours is added back: 0 none, 0.5 a clear edge, past 1 halos.
uniform float amount : hint_range(0.0, 2.0) = 0.5;

void fragment() {
	vec2 px = SCREEN_PIXEL_SIZE;
	vec3 c = textureLod(screen_tex, SCREEN_UV, 0.0).rgb;
	vec3 around = textureLod(screen_tex, SCREEN_UV + vec2(px.x, 0.0), 0.0).rgb + textureLod(screen_tex, SCREEN_UV - vec2(px.x, 0.0), 0.0).rgb
		+ textureLod(screen_tex, SCREEN_UV + vec2(0.0, px.y), 0.0).rgb + textureLod(screen_tex, SCREEN_UV - vec2(0.0, px.y), 0.0).rgb;
	// A flat area equals its neighbours and is left as it is; only edges change.
	COLOR = vec4(clamp(c + (c - around * 0.25) * amount, 0.0, 1.0), 1.0);
}
