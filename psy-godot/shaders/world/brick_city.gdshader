// Brick-built miniature buildings. Vertex colour alpha = 1 marks brick walls
// (seams + windows); alpha = 0 marks studs/roof details; alpha 0.5 / 0.25
// mark the clock tower's hour / minute hands (rotated here, about the face).
// After the watch is wound (psy_onset) every building inhales and exhales
// around its base, out of phase with its neighbours.
// Milestone 4 (psy_fx_city): the city becomes unnervingly alive. Buildings
// lean toward whoever is looking, windows that face the viewer light up as
// if the city has turned its eyes to you, light ripples outward from the
// clock tower in time with the breath, and `growth` (changed by the script
// only while the city is out of view) rearranges the skyline.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/include/psy_common.gdshaderinc"
#include "res://shaders/include/psy_room.gdshaderinc"

instance uniform vec3 brick_color : source_color = vec3(0.7, 0.1, 0.08);
instance uniform float building_height = 0.1;
instance uniform float phase_offset = 0.0;
instance uniform float window_seed = 0.0;
instance uniform float growth = 1.0;
instance uniform float hour_angle = 0.0;
instance uniform float minute_angle = 0.0;
instance uniform float hand_pivot_y = 0.0;

uniform float stud_pitch = 0.008;
uniform float brick_h = 0.0096;
uniform float breathe_strength = 0.07;
// World position of the clock tower's base (set by MiniatureCity).
uniform vec3 tower_world = vec3(0.0);

varying vec3 opos;
varying vec3 onrm;
varying float body;
varying float breath;
varying vec3 wpos;

void vertex() {
	// Clock hands turn about the centre of the +Z clock face.
	if (COLOR.a > 0.15 && COLOR.a < 0.75) {
		float ang = COLOR.a > 0.4 ? hour_angle : minute_angle;
		vec2 p = VERTEX.xy - vec2(0.0, hand_pivot_y);
		p = psy_rot(-ang) * p;
		VERTEX.xy = p + vec2(0.0, hand_pivot_y);
	}
	VERTEX.y *= growth;
	opos = VERTEX;
	onrm = NORMAL;
	body = step(0.99, COLOR.a);
	float h = clamp(VERTEX.y / max(building_height * growth, 0.001), 0.0, 1.0);
	float ph = psy_breath_phase * 1.1 + phase_offset;
	float b = sin(ph);
	breath = b;
	float amt = (psy_onset * (breathe_strength + psy_intensity * 0.08) + psy_ending * 0.25) * psy_motion_scale;
	float bulge = 0.3 + 0.7 * sin(h * 3.14159);
	VERTEX.xz *= 1.0 + amt * b * bulge;
	VERTEX.y *= 1.0 + amt * 0.45 * b;
	VERTEX.x += sin(ph * 0.5 + phase_offset * 2.0) * amt * 0.2 * h * h * building_height;
	VERTEX.z += cos(ph * 0.37 + phase_offset) * amt * 0.16 * h * h * building_height;

	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Lean toward the viewer, like plants toward light.
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec2 to_cam = CAMERA_POSITION_WORLD.xz - origin.xz;
	float dist = length(to_cam);
	vec2 lean_dir = to_cam / max(dist, 0.001);
	float lean = psy_fx_city * 0.32 * h * h * building_height * smoothstep(4.0, 0.6, dist);
	vec3 moved = wp + vec3(lean_dir.x, 0.0, lean_dir.y) * lean;
	moved = psy_room_warp(moved, CAMERA_POSITION_WORLD);
	VERTEX += psy_world_to_model_delta(MODEL_MATRIX, moved - wp);
	wpos = wp;
}

void fragment() {
	vec3 rim;
	if (psy_materialize_mask(wpos, rim) < 0.5) {
		discard;
	}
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
			* step(opos.y, building_height * growth - brick_h * 1.5);
	float is_window_col = step(abs(mod(colw, 2.0)), 0.1);
	float r = psy_hash13(vec3(row, colw, window_seed + onrm.x * 3.0 + onrm.z * 7.0));
	float window = is_window_row * is_window_col * step(0.3, r) * vertical * body;

	// Which windows are lit. The city turns its eyes toward you: windows that
	// face the camera light up; a slow wave of light rolls out from the tower.
	float city = clamp(psy_fx_city, 0.0, 1.0);
	float facing = smoothstep(0.25, 0.95, dot(NORMAL, VIEW));
	float wave = sin(distance(wpos.xz, tower_world.xz) * 55.0 - psy_breath_phase * 1.1) * 0.5 + 0.5;
	float threshold = 0.62 - city * (0.42 * facing + 0.18 * wave);
	float lit = smoothstep(threshold - 0.04, threshold + 0.04, r);
	float pulse = 1.0 + psy_onset * 0.9 * breath * psy_motion_scale;

	vec3 col = base * (1.0 - seam * 0.45);
	vec3 glass = mix(vec3(0.02, 0.03, 0.05), vec3(1.0, 0.72, 0.32) * 0.6, lit);
	ALBEDO = mix(col, glass, window);
	EMISSION = vec3(1.0, 0.65, 0.3) * window * lit * 0.9 * pulse * (1.0 + city * facing * 0.6) + rim;
	ROUGHNESS = mix(0.32, 0.1, window);
	SPECULAR = 0.55;
}
