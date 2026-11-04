// Unshaded night backdrop seen through the bedroom window.
shader_type spatial;
render_mode unshaded, cull_disabled;
#include "res://shaders/include/psy_common.gdshaderinc"
#include "res://shaders/include/psy_room.gdshaderinc"

varying vec3 world_pos;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_pos = wp;
	if (psy_room_active > 0.5) {
		VERTEX += psy_world_to_model_delta(MODEL_MATRIX, psy_room_warp(wp, CAMERA_POSITION_WORLD) - wp);
	}
}

void fragment() {
	vec3 rim;
	if (psy_materialize_mask(world_pos, rim) < 0.5) {
		discard;
	}
	vec2 uv = UV;
	vec3 col = mix(vec3(0.05, 0.07, 0.12), vec3(0.005, 0.008, 0.02), uv.y);
	vec2 moon = vec2(0.68, 0.25);
	float d = length((uv - moon) * vec2(1.0, 1.0));
	col += vec3(0.75, 0.8, 0.95) * smoothstep(0.075, 0.068, d) * 1.6;
	col += vec3(0.2, 0.25, 0.4) * smoothstep(0.35, 0.0, d) * 0.5;
	float stars = step(0.997, psy_hash12(floor(uv * 300.0)));
	col += vec3(stars) * 0.6 * (0.5 + 0.5 * sin(TIME * 3.0 + uv.x * 50.0));
	// rooftops silhouette
	float roof = step(uv.y, 0.98 - 0.12 * step(0.5, fract(uv.x * 3.0)) - 0.06 * step(0.7, fract(uv.x * 7.0)));
	col = mix(col, vec3(0.004), 1.0 - roof);
	col *= 1.0 + psy_intensity * psy_distortion_scale * 0.3 * sin(psy_breath_phase + uv.y * 4.0);
	ALBEDO = col + rim;
}
