// Tiny headlights crawling along the miniature city's roads (MultiMesh).
// INSTANCE_CUSTOM: x = road length (m), y = speed, z = phase, w = direction.
// They creep forward in time with the shared breath (surging on the inhale,
// almost stopping on the exhale) and only exist once the city is alive.
shader_type spatial;
render_mode unshaded, shadows_disabled;
#include "res://shaders/include/psy_common.gdshaderinc"
#include "res://shaders/include/psy_room.gdshaderinc"

varying float glow;

void vertex() {
	float len = INSTANCE_CUSTOM.x;
	float t = psy_breath_phase + 0.85 * sin(psy_breath_phase);
	float along = fract(INSTANCE_CUSTOM.z + t * INSTANCE_CUSTOM.y * 0.02) * len;
	float city = clamp(psy_fx_city, 0.0, 1.0);
	VERTEX *= step(0.02, city);
	VERTEX.z += along * INSTANCE_CUSTOM.w;
	glow = city;
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	VERTEX += psy_world_to_model_delta(MODEL_MATRIX, psy_room_warp(wp, CAMERA_POSITION_WORLD) - wp);
}

void fragment() {
	ALBEDO = vec3(1.0, 0.86, 0.6) * 2.4 * glow;
}
