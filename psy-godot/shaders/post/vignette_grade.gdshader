// Always-on mood grade: vignette, film grain, desaturation; tints red and
// pulses during the ending; flashes with lightning.
// Milestone 4 (psy_fx_color): colour slowly loses its anchor. Hues drift on
// a slow rotation that differs between shadows and highlights (split toning),
// and warm colours bloom in saturation, breathing with the room.
shader_type canvas_item;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float vignette = 0.45;
uniform float grain = 0.045;
uniform float saturation = 0.85;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec3 col = texture(screen_tex, uv).rgb;
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	float sat = saturation + psy_intensity * 0.35 * psy_distortion_scale - psy_ending * 0.4;
	col = mix(vec3(lum), col, sat);
	float cfx = psy_fx_color;
	if (cfx > 0.001) {
		float shade = smoothstep(0.0, 0.35, lum);
		float drift = sin(TIME * 0.047) * 0.6 + sin(TIME * 0.019 + 1.3) * 0.4;
		float angle = cfx * (0.2 * drift + 0.1 * sin(psy_breath_phase) * (1.0 - shade) - 0.08 * shade);
		col = psy_hue_rotate(col, angle);
		vec3 shadows = vec3(0.92, 0.97, 1.12);
		vec3 highs = vec3(1.1, 1.0, 0.86);
		col *= mix(vec3(1.0), mix(shadows, highs, shade), cfx * 0.45);
		float warm = clamp((col.r - col.b) * 2.0, 0.0, 1.0);
		float l2 = dot(col, vec3(0.299, 0.587, 0.114));
		col = mix(vec3(l2), col, 1.0 + warm * cfx * 0.18 * (0.8 + 0.2 * sin(psy_breath_phase)));
	}
	vec2 c = uv - 0.5;
	float v = vignette + psy_intensity * 0.25 + psy_ending * 0.5 + 0.08 * sin(psy_breath_phase) * psy_intensity * psy_motion_scale;
	col *= 1.0 - smoothstep(0.25, 0.85, length(c) * (1.0 + v)) * clamp(v + 0.3, 0.0, 1.0);
	float n = psy_hash12(uv * vec2(1920.0, 1080.0) + fract(TIME * 37.0) * 100.0) - 0.5;
	col += n * (grain + psy_ending * 0.08);
	float pulse = 0.5 + 0.5 * sin(TIME * 2.2);
	col = mix(col, col * vec3(1.5, 0.35, 0.3) + vec3(0.04, 0.0, 0.0), psy_ending * (0.55 + 0.25 * pulse));
	COLOR = vec4(col, 1.0);
}
