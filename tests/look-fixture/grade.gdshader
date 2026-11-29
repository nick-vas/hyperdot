shader_type canvas_item;

uniform float vignette : hint_range(0.0, 1.0) = 0.6;
uniform vec4 tint : source_color = vec4(1.0);

void fragment() {
	float d = distance(SCREEN_UV, vec2(0.5));
	COLOR = vec4(tint.rgb * (1.0 - smoothstep(0.4, 0.8, d) * vignette), 0.0);
}
