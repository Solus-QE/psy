// Thin transparent glass (clock trunk, window panes, watch crystal) that
// follows the room field like the frames around it.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
#include "res://shaders/include/psy_common.gdshaderinc"
#include "res://shaders/include/psy_room.gdshaderinc"

uniform vec4 albedo : source_color = vec4(0.55, 0.65, 0.75, 0.12);
uniform float room_field = 1.0;

void vertex() {
	if (psy_room_active > 0.5 && room_field > 0.5) {
		vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
		VERTEX += psy_world_to_model_delta(MODEL_MATRIX, psy_room_warp(wp, CAMERA_POSITION_WORLD) - wp);
	}
}

void fragment() {
	ALBEDO = albedo.rgb;
	ALPHA = albedo.a * psy_materialize;
	ROUGHNESS = 0.05;
	SPECULAR = 0.9;
}
