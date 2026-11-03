// Brick-built miniature buildings. Vertex colour alpha = 1 marks brick walls
// (seams + windows); alpha = 0 marks studs/roof details.
// After the watch is wound (psy_onset) every building inhales and exhales
// around its base, out of phase with its neighbours.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/include/psy_common.gdshaderinc"

instance uniform vec3 brick_color : source_color = vec3(0.7, 0.1, 0.08);
instance uniform float building_height = 0.1;
instance uniform float phase_offset = 0.0;
instance uniform float window_seed = 0.0;

uniform float stud_pitch = 0.008;
uniform float brick_h = 0.0096;
uniform float breathe_strength = 0.07;

varying vec3 opos;
varying vec3 onrm;
varying float body;
varying float breath;

void vertex() {
	opos = VERTEX;
	onrm = NORMAL;
	body = COLOR.a;
	float h = clamp(VERTEX.y / max(building_height, 0.001), 0.0, 1.0);
	float ph = psy_breath_phase * 1.1 + phase_offset;
	float b = sin(ph);
	breath = b;
	float amt = psy_onset * (breathe_strength + psy_intensity * 0.08) + psy_ending * 0.25;
	float bulge = 0.3 + 0.7 * sin(h * 3.14159);
	VERTEX.xz *= 1.0 + amt * b * bulge;
	VERTEX.y *= 1.0 + amt * 0.45 * b;
	VERTEX.x += sin(ph * 0.5 + phase_offset * 2.0) * amt * 0.2 * h * h * building_height;
	VERTEX.z += cos(ph * 0.37 + phase_offset) * amt * 0.16 * h * h * building_height;
}

void fragment() {
	vec3 base = mix(COLOR.rgb, brick_color, body);
	float vertical = 1.0 - abs(onrm.y);
	float row = floor(opos.y / brick_h + 0.001);
	float u = abs(onrm.x) > 0.5 ? opos.z : opos.x;
	float ustag = u + mod(row, 2.0) * stud_pitch * 2.0;
	float fy = fract(opos.y / brick_h + 0.001);
	float fu = fract(ustag / (stud_pitch * 4.0));
	float seam = max(1.0 - smoothstep(0.0, 0.07, fy), 1.0 - smoothstep(0.0, 0.025, min(fu, 1.0 - fu)));
	seam *= vertical * body;

	// windows: every third row, every other 2-stud column
	float colw = floor(u / (stud_pitch * 2.0));
	float is_window_row = step(2.0, row) * step(abs(mod(row, 3.0) - 1.0), 0.1)
			* step(opos.y, building_height - brick_h * 1.5);
	float is_window_col = step(abs(mod(colw, 2.0)), 0.1);
	float r = psy_hash13(vec3(row, colw, window_seed + onrm.x * 3.0 + onrm.z * 7.0));
	float window = is_window_row * is_window_col * step(0.3, r) * vertical * body;
	float lit = step(0.62, r);
	float pulse = 1.0 + psy_onset * 0.9 * breath;

	vec3 col = base * (1.0 - seam * 0.45);
	vec3 glass = mix(vec3(0.02, 0.03, 0.05), vec3(1.0, 0.72, 0.32) * 0.6, lit);
	ALBEDO = mix(col, glass, window);
	EMISSION = vec3(1.0, 0.65, 0.3) * window * lit * 0.9 * pulse;
	ROUGHNESS = mix(0.32, 0.1, window);
	SPECULAR = 0.55;
}
