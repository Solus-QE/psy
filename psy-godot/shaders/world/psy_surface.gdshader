// Generic breathing surface: flat colour + grime noise.
// Used for plaster, stone, fabric, metal and most props. In the room it
// follows the room field and its prop's perceived size; plaster
// (pattern_emerge = 1) grows faint form-constant lattices as patterns emerge.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/include/psy_common.gdshaderinc"
#include "res://shaders/include/psy_room.gdshaderinc"

uniform vec3 albedo : source_color = vec3(0.5);
uniform float roughness : hint_range(0.0, 1.0) = 0.8;
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float specular_amount : hint_range(0.0, 1.0) = 0.5;
uniform float noise_scale = 6.0;
uniform float noise_amount : hint_range(0.0, 1.0) = 0.25;
uniform float breathe_amount = 0.025;
uniform vec3 emission_color : source_color = vec3(0.0);
uniform float emission_energy = 0.0;
// 0 = this surface ignores the room field (e.g. the wristwatch on the camera).
uniform float room_field = 1.0;
// 1 = form-constant lattices surface through it (plaster ceiling and walls).
uniform float pattern_emerge = 0.0;
// 1 = multiply the albedo by the vertex colour (book spines, city baseplate, roads).
uniform float use_vertex_color = 0.0;

varying vec3 obj_pos;
varying vec3 world_pos;
varying vec3 world_nrm;
varying vec3 vcol;

void vertex() {
	obj_pos = VERTEX;
	vcol = mix(vec3(1.0), COLOR.rgb, use_vertex_color);
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_pos = wp;
	world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	if (psy_room_active > 0.5) {
		if (room_field > 0.5) {
			VERTEX += psy_world_to_model_delta(MODEL_MATRIX, psy_room_warp(wp, CAMERA_POSITION_WORLD) - wp);
		}
	} else {
		VERTEX = psy_breathe_model(VERTEX, MODEL_MATRIX[3].xyz, breathe_amount);
	}
}

void fragment() {
	vec3 rim;
	if (psy_materialize_mask(world_pos, rim) < 0.5) {
		discard;
	}
	float n = psy_fbm3(obj_pos * noise_scale);
	vec3 col = albedo * vcol * (1.0 - noise_amount * n);
	if (pattern_emerge > 0.0 && psy_fx_pattern > 0.001) {
		vec3 a = abs(world_nrm);
		vec2 p = a.y > 0.5 ? world_pos.xz : (a.x > 0.5 ? world_pos.zy : world_pos.xy);
		vec2 q = psy_rot(TIME * 0.01) * p * 2.2;
		float lattice = psy_form_lattice(q + vec2(sin(psy_breath_phase) * 0.05, TIME * 0.015), 0.05);
		float spiral = psy_form_spiral(p - vec2(0.0, 0.0), 5.0, TIME * 0.4) * smoothstep(3.5, 0.5, length(p));
		float form = max(lattice, spiral * a.y) * clamp(psy_fx_pattern, 0.0, 1.0) * pattern_emerge;
		col = mix(col, col * vec3(1.25, 1.12, 0.9) + vec3(0.03, 0.02, 0.0), form * 0.45);
	}
	ALBEDO = col;
	ROUGHNESS = clamp(roughness + (n - 0.5) * 0.15, 0.0, 1.0);
	METALLIC = metallic;
	SPECULAR = specular_amount;
	EMISSION = emission_color * emission_energy + rim;
}
