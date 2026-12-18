// Vignette (#414): darkens the picture toward its corners. Godot has no vignette setting. Copied from the kit's
// templates/post; tests/Test-PostProcessing.ps1 draws it under Forward+, Mobile and Compatibility.
// On a ColorRect covering the screen (anchors full rect, mouse filter Ignore) in a CanvasLayer: layer -1 shades the 3D
// world and leaves the UI alone; a higher layer shades the UI too. One layer per screen shader: two in one layer both
// read the picture from before either, so only the last shows.
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
// What the corners keep: 0.35 leaves them at 65% of their brightness (of the displayed value, not the light).
uniform float strength : hint_range(0.0, 1.0) = 0.35;
// Where the darkening starts, as a distance from the centre: 0 the centre, 1 a corner. Inside it nothing changes.
uniform float radius : hint_range(0.0, 1.0) = 0.5;
// What the corners fade to: black, or a colour for a dream or a damage look.
uniform vec4 color : source_color = vec4(0.0, 0.0, 0.0, 1.0);

void fragment() {
	vec3 c = textureLod(screen_tex, SCREEN_UV, 0.0).rgb;
	// Round on screen, not stretched by the aspect ratio: x is scaled by width / height.
	vec2 aspect = vec2(SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x, 1.0);
	float r = length((SCREEN_UV - 0.5) * aspect) / length(0.5 * aspect);
	float amount = strength * smoothstep(radius, 1.0, r);
	COLOR = vec4(mix(c, color.rgb, amount), 1.0);
}
