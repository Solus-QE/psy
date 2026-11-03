// Victorian damask wallpaper in world space; the motif crawls subtly once
// perception shifts.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform vec3 color_base : source_color = vec3(0.16, 0.20, 0.15);
uniform vec3 color_motif : source_color = vec3(0.30, 0.27, 0.16);
uniform vec3 color_stripe : source_color = vec3(0.11, 0.14, 0.10);
uniform float breathe_amount = 0.012;

varying vec3 wpos;
varying vec3 wnorm;

void vertex() {
	VERTEX = psy_breathe_model(VERTEX, MODEL_MATRIX[3].xyz, breathe_amount);
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	float u = abs(wnorm.x) > 0.5 ? wpos.z : wpos.x;
	float v = wpos.y;
	u += sin(v * 3.0 + psy_breath_phase) * 0.03 * psy_intensity;
	v += sin(u * 2.0 - psy_breath_phase * 0.7) * 0.03 * psy_intensity;
	vec2 cell = vec2(u / 0.26, v / 0.34);
	cell.x += 0.5 * mod(floor(cell.y), 2.0);
	vec2 f = fract(cell) - 0.5;
	float ang = atan(f.y, f.x);
	float r = length(f * vec2(1.0, 0.75));
	float petal = 0.2 + 0.07 * cos(ang * 4.0) + 0.03 * cos(ang * 8.0);
	float motif = smoothstep(petal + 0.015, petal, r) * (1.0 - smoothstep(0.07, 0.05, r) * 0.6);
	float ring = smoothstep(0.012, 0.0, abs(r - 0.3)) * 0.6;
	float stripe = step(0.47, abs(fract(u / 0.26) - 0.5));
	vec3 c = mix(color_base, color_stripe, stripe * 0.8);
	c = mix(c, color_motif, clamp(motif + ring, 0.0, 1.0) * 0.7);
	// grime: darker near floor and ceiling, water stains
	float stain = psy_fbm2(vec2(u, v) * 1.3);
	c *= mix(0.55, 1.0, smoothstep(0.0, 0.9, wpos.y)) * mix(1.0, 0.7, smoothstep(2.6, 3.4, wpos.y));
	c *= 0.75 + 0.35 * stain;
	ALBEDO = c;
	ROUGHNESS = 0.85;
	SPECULAR = 0.3;
}
