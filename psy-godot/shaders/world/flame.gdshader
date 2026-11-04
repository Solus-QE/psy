// Flickering additive flame / ember glow.
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, shadows_disabled;
#include "res://shaders/include/psy_common.gdshaderinc"
#include "res://shaders/include/psy_room.gdshaderinc"

uniform vec3 color : source_color = vec3(1.0, 0.55, 0.18);
uniform float energy = 3.0;
uniform float flicker_speed = 9.0;

varying float flick;

void vertex() {
	float seed = dot(MODEL_MATRIX[3].xyz, vec3(12.9, 78.2, 37.7));
	flick = 0.75 + 0.35 * psy_noise2(vec2(TIME * flicker_speed, seed));
	VERTEX.y *= flick;
	VERTEX.x += sin(TIME * 13.0 + seed) * 0.08 * VERTEX.y;
	if (psy_room_active > 0.5) {
		vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
		VERTEX += psy_world_to_model_delta(MODEL_MATRIX, psy_room_warp(wp, CAMERA_POSITION_WORLD) - wp);
	}
}

void fragment() {
	float fres = pow(clamp(dot(NORMAL, VIEW), 0.0, 1.0), 1.5);
	ALBEDO = color * energy * flick * fres * psy_materialize;
}
