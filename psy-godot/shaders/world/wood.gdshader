// Procedural wood grain (grain runs along the object's local X axis by
// default; set grain_axis to 1 for Y, 2 for Z). In the room the mesh follows
// the room field and its prop's perceived size (psy_room.gdshaderinc).
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/include/psy_common.gdshaderinc"
#include "res://shaders/include/psy_room.gdshaderinc"

uniform vec3 color_dark : source_color = vec3(0.10, 0.045, 0.02);
uniform vec3 color_light : source_color = vec3(0.30, 0.15, 0.07);
uniform float grain_scale = 1.0;
uniform int grain_axis = 0;
uniform float roughness_base : hint_range(0.0, 1.0) = 0.5;
uniform float breathe_amount = 0.025;

varying vec3 obj_pos;
varying vec3 world_pos;

void vertex() {
	obj_pos = VERTEX;
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_pos = wp;
	if (psy_room_active > 0.5) {
		VERTEX += psy_world_to_model_delta(MODEL_MATRIX, psy_room_warp(wp, CAMERA_POSITION_WORLD) - wp);
	} else {
		VERTEX = psy_breathe_model(VERTEX, MODEL_MATRIX[3].xyz, breathe_amount);
	}
}

void fragment() {
	vec3 rim;
	if (psy_materialize_mask(world_pos, rim) < 0.5) {
		discard;
	}
	vec3 p = obj_pos * grain_scale;
	if (grain_axis == 1) { p = p.yxz; }
	else if (grain_axis == 2) { p = p.zyx; }
	float warp = psy_fbm3(vec3(p.x * 0.8, p.y * 6.0, p.z * 6.0));
	float rings = sin((p.y * 0.7 + p.z) * 70.0 + warp * 14.0) * 0.5 + 0.5;
	float fine = psy_noise3(vec3(p.x * 4.0, p.y * 180.0, p.z * 180.0));
	float t = clamp(warp * 0.6 + rings * 0.3 + fine * 0.2, 0.0, 1.0);
	ALBEDO = mix(color_dark, color_light, t);
	ROUGHNESS = clamp(roughness_base - rings * 0.08 + fine * 0.1, 0.05, 1.0);
	SPECULAR = 0.45;
	EMISSION = rim;
}
