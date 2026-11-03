// World-space plank floor (planks run along X).
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform vec3 color_dark : source_color = vec3(0.07, 0.035, 0.018);
uniform vec3 color_light : source_color = vec3(0.24, 0.12, 0.06);
uniform float plank_width = 0.16;

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float row = floor(wpos.z / plank_width);
	float plank_len = 1.4 + psy_hash12(vec2(row, 3.1)) * 1.2;
	float xo = wpos.x + psy_hash12(vec2(row, 7.7)) * plank_len;
	float col = floor(xo / plank_len);
	float id = psy_hash12(vec2(row, col));
	float fz = fract(wpos.z / plank_width);
	float fx = fract(xo / plank_len);
	float gap = smoothstep(0.0, 0.035, fz) * smoothstep(1.0, 0.965, fz) * smoothstep(0.0, 0.004, fx) * smoothstep(1.0, 0.996, fx);
	float grain = psy_fbm3(vec3(xo * 1.5, wpos.z * 40.0, id * 10.0));
	float streak = sin(wpos.z * 200.0 + grain * 10.0) * 0.5 + 0.5;
	vec3 c = mix(color_dark, color_light, clamp(grain * 0.7 + streak * 0.15 + id * 0.35, 0.0, 1.0));
	// subtle crawl of the grain once perception shifts
	c *= 1.0 + 0.15 * psy_intensity * sin(xo * 3.0 + psy_breath_phase * 2.0);
	ALBEDO = c * mix(0.25, 1.0, gap);
	ROUGHNESS = mix(0.9, 0.42 + streak * 0.1, gap);
	SPECULAR = 0.4;
}
