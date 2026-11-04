// Heavy distortion for the ending: slice tearing, double vision, inversion.
// Only visible while psy_ending > 0. With psy_flash_safe (the default) the
// inversion is a slow partial wash (~0.3 Hz) instead of 12 Hz flickers, and
// tearing re-randomises at most 3 times a second.
shader_type canvas_item;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;

void fragment() {
	vec2 uv = SCREEN_UV;
	float e = psy_ending;
	bool safe = psy_flash_safe > 0.5;
	float t = floor(TIME * (safe ? 3.0 : 12.0));
	float band = floor(uv.y * 24.0);
	float tear = (psy_hash12(vec2(band, t)) - 0.5) * step(0.8, psy_hash12(vec2(band * 1.7, t + 3.0)));
	uv.x += tear * 0.12 * e * psy_distortion_scale;
	vec2 c = uv - 0.5;
	float zoom = 1.0 - 0.06 * e * psy_motion_scale * (0.5 + 0.5 * sin(TIME * 1.3));
	vec3 a = texture(screen_tex, uv).rgb;
	vec3 b = texture(screen_tex, clamp(0.5 + c * zoom + vec2(sin(TIME * 0.7), cos(TIME * 0.9)) * 0.01 * e, 0.0, 1.0)).rgb;
	vec3 col = mix(a, max(a, b), 0.6 * e);
	float invert;
	if (safe) {
		invert = smoothstep(0.55, 1.0, 0.5 + 0.5 * sin(TIME * 1.9)) * 0.45 * e;
	} else {
		invert = step(0.93, psy_hash12(vec2(t, 9.1))) * e * 0.85;
	}
	col = mix(col, 1.0 - col, invert);
	COLOR = vec4(col, 1.0);
}
