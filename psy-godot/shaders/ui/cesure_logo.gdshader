// Studio ident shader: a 1024x283 logo split by a vertical bar '|'
// (assets/ui/cesure_logo.png, assets/ui/ricky2_logo.png; MainMenu.STUDIO_IDENTS).
// The bar draws in cleanly; the words on either side cleave out smoothly from
// the cut, then burn away into embers at the end. bar_x0/bar_x1 give the bar's
// horizontal span in the logo (UV), so any logo laid out this way works.
shader_type canvas_item;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform sampler2D logo_tex : source_color, filter_linear;
uniform float bar_slash : hint_range(0.0, 1.0) = 0.0;
uniform float cleave : hint_range(0.0, 1.0) = 0.0;
uniform float blur_amount : hint_range(0.0, 1.0) = 0.0;
uniform float sheen_pos : hint_range(-0.5, 1.5) = -0.3;
uniform float shear : hint_range(-1.0, 1.0) = 0.0;
uniform float ember_pulse : hint_range(0.0, 1.0) = 0.0;
uniform float dissolve : hint_range(0.0, 1.0) = 0.0;
uniform float bar_x0 : hint_range(0.0, 1.0) = 0.345;
uniform float bar_x1 : hint_range(0.0, 1.0) = 0.367;
// Off: no bar is drawn; the words still part at the gap between bar_x0 and bar_x1.
uniform bool show_bar = true;

const float BAR_Y0 = 0.1025;
const float BAR_Y1 = 0.8975;

float sample_word_alpha(vec2 uv, float shift_left, float shift_right) {
	if (uv.x < bar_x0 - 0.008) {
		vec2 p = vec2(uv.x - shift_left, uv.y);
		if (p.x < 0.01 || p.x > bar_x0 - 0.008 || p.y < 0.0 || p.y > 1.0) {
			return 0.0;
		}
		return texture(logo_tex, p).a;
	} else if (uv.x > bar_x1 + 0.008) {
		vec2 p = vec2(uv.x + shift_right, uv.y);
		if (p.x < bar_x1 + 0.008 || p.x > 0.995 || p.y < 0.0 || p.y > 1.0) {
			return 0.0;
		}
		return texture(logo_tex, p).a;
	}
	return 0.0;
}

void fragment() {
	vec2 uv = UV;
	float c_ease = smoothstep(0.0, 1.0, cleave);
	float shift_left = (1.0 - c_ease) * 0.24;
	float shift_right = (1.0 - c_ease) * 0.48;

	float word_a = sample_word_alpha(uv, shift_left, shift_right) * smoothstep(0.0, 0.20, cleave);
	vec3 bone = vec3(0.94, 0.90, 0.82);
	vec3 ember = vec3(0.92, 0.42, 0.20);
	vec3 col = bone * word_a;

	// Clean vertical bar '|' between bar_x0 and bar_x1
	float bar_end_y = mix(BAR_Y0, BAR_Y1, smoothstep(0.0, 1.0, bar_slash));
	float in_bar_y = smoothstep(BAR_Y0 - 0.008, BAR_Y0 + 0.006, uv.y)
		* (1.0 - smoothstep(bar_end_y - 0.010, bar_end_y + 0.008, uv.y));
	float bar_half_w = 0.0074;
	float bar_d = abs(uv.x - (0.5 * (bar_x0 + bar_x1)));
	float bar_a = (1.0 - smoothstep(bar_half_w * 0.65, bar_half_w, bar_d)) * in_bar_y * step(0.001, bar_slash) * 0.68 * float(show_bar);
	vec3 bar_col = vec3(0.68, 0.65, 0.60);

	vec3 final_col = col + bar_col * bar_a;
	float final_a = clamp(max(word_a, bar_a), 0.0, 1.0);

	// Burn away into drifting embers at the end of the ident
	if (dissolve > 0.001) {
		float n = psy_fbm2(uv * vec2(18.0, 6.0) + vec2(0.0, TIME * 0.6));
		float edge = smoothstep(dissolve - 0.18, dissolve + 0.05, n);
		float rim = smoothstep(dissolve - 0.22, dissolve - 0.02, n) - edge;
		final_col = final_col * edge + ember * 1.4 * rim * final_a;
		final_a *= clamp(edge + rim, 0.0, 1.0) * (1.0 - smoothstep(0.82, 1.0, dissolve));
	}

	COLOR = vec4(final_col, final_a);
}
