// Chromatic aberration (#414): red and blue split apart toward the edges, as a cheap lens does. Godot has no setting for
// it. Copied from the kit's templates/post; tests/Test-PostProcessing.ps1 draws it under Forward+, Mobile and
// Compatibility. Put it on a ColorRect covering the screen in a CanvasLayer of its own, as the vignette (two screen
// shaders in one layer: only the last shows). Keep it small: past 3 pixels at 1080p it reads as a broken screen; a hit or a dazed state can raise it for a moment.
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
// How far red moves outward and blue inward at the left and right edges, in screen pixels. The centre never moves.
uniform float pixels : hint_range(0.0, 16.0) = 2.0;

void fragment() {
	// From the centre: -1 at the left edge, 1 at the right, so the shift grows toward the edges.
	vec2 from_centre = (SCREEN_UV - 0.5) * 2.0;
	vec2 shift = from_centre * pixels * SCREEN_PIXEL_SIZE;
	// Sampling nearer the centre moves the picture outward: red is read from inside, blue from outside.
	float r = textureLod(screen_tex, SCREEN_UV - shift, 0.0).r;
	float g = textureLod(screen_tex, SCREEN_UV, 0.0).g;
	float b = textureLod(screen_tex, SCREEN_UV + shift, 0.0).b;
	COLOR = vec4(r, g, b, 1.0);
}
