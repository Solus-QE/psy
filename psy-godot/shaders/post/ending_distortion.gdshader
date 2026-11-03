// Heavy distortion for the ending: slice tearing, double vision, inversion
// flickers. Only visible while psy_ending > 0.
shader_type canvas_item;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;

void fragment() {
	vec2 uv = SCREEN_UV;
	float e = psy_ending;
	float t = floor(TIME * 12.0);
	float band = floor(uv.y * 24.0);
	float tear = (psy_hash12(vec2(band, t)) - 0.5) * step(0.8, psy_hash12(vec2(band * 1.7, t + 3.0)));
	uv.x += tear * 0.12 * e;
	vec2 c = uv - 0.5;
	float zoom = 1.0 - 0.06 * e * (0.5 + 0.5 * sin(TIME * 1.3));
	vec3 a = texture(screen_tex, uv).rgb;
	vec3 b = texture(screen_tex, clamp(0.5 + c * zoom + vec2(sin(TIME * 0.7), cos(TIME * 0.9)) * 0.01 * e, 0.0, 1.0)).rgb;
	vec3 col = mix(a, max(a, b), 0.6 * e);
	float invert = step(0.93, psy_hash12(vec2(t, 9.1))) * e;
	col = mix(col, 1.0 - col, invert * 0.85);
	COLOR = vec4(col, 1.0);
}
