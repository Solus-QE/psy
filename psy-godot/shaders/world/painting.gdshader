// Oil paintings on a QuadMesh (UV 0..1).
// mode 0: a stormy plains landscape with a distant figure; the figure grows
//         as the real entity approaches (psy_entity).
// mode 1: a faceless portrait whose eyes open once perception shifts.
shader_type spatial;
render_mode diffuse_burley;
#include "res://shaders/include/psy_common.gdshaderinc"
#include "res://shaders/include/psy_room.gdshaderinc"

uniform int mode = 0;
// Milestone 5 (RoomContamination): an earlier memory seeping into the
// landscape. echo_amount 0 leaves the painting exactly as it was.
uniform vec3 echo_sky_low = vec3(0.32, 0.31, 0.24);
uniform vec3 echo_sky_high = vec3(0.07, 0.08, 0.09);
uniform float echo_amount = 0.0;
// 0 none, 1 a pale standing figure (a statue), 2 a spire, 3 a bare tree, on the horizon.
uniform int echo_mark = 0;

varying vec3 world_pos;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_pos = wp;
	if (psy_room_active > 0.5) {
		VERTEX += psy_world_to_model_delta(MODEL_MATRIX, psy_room_warp(wp, CAMERA_POSITION_WORLD) - wp);
	}
}

float figure(vec2 uv, vec2 base, float h) {
	vec2 p = (uv - base) / max(h, 0.0001);
	float body = step(abs(p.x), 0.06 * (1.0 - p.y * 0.5)) * step(0.0, p.y) * step(p.y, 0.85);
	float head = step(length((p - vec2(0.0, 0.93)) * vec2(1.0, 0.8)), 0.08);
	return clamp(body + head, 0.0, 1.0);
}

void fragment() {
	vec3 rim;
	if (psy_materialize_mask(world_pos, rim) < 0.5) {
		discard;
	}
	vec2 uv = vec2(UV.x, 1.0 - UV.y);
	float brush = psy_fbm2(uv * vec2(60.0, 25.0)) - 0.5;
	vec3 col;
	if (mode == 0) {
		float horizon = 0.38 + 0.02 * sin(uv.x * 6.0);
		vec3 sky_low = mix(vec3(0.32, 0.31, 0.24), echo_sky_low, echo_amount);
		vec3 sky_high = mix(vec3(0.07, 0.08, 0.09), echo_sky_high, echo_amount);
		float clouds = psy_fbm2(uv * vec2(4.0, 7.0) + vec2(psy_breath_phase * 0.01 * psy_intensity, 0.0));
		col = mix(sky_low, sky_high, smoothstep(horizon, 1.0, uv.y));
		col = mix(col, vec3(0.05, 0.05, 0.06), smoothstep(0.45, 0.75, clouds) * smoothstep(horizon, horizon + 0.2, uv.y));
		vec3 grass = mix(vec3(0.20, 0.18, 0.08), vec3(0.06, 0.07, 0.03), smoothstep(horizon, 0.0, uv.y));
		float trees = step(uv.y, horizon + 0.03 + 0.02 * psy_noise2(vec2(uv.x * 40.0, 0.0))) * step(horizon - 0.005, uv.y);
		col = mix(col, vec3(0.04, 0.05, 0.04), trees);
		col = mix(col, grass, step(uv.y, horizon));
		if (echo_mark > 0) {
			vec2 mp = (uv - vec2(0.22, horizon - 0.01)) / 0.12;
			float m = 0.0;
			if (echo_mark == 1) {
				m = step(abs(mp.x), 0.07 * (1.0 - mp.y * 0.3)) * step(0.0, mp.y) * step(mp.y, 0.7)
						+ step(length((mp - vec2(0.0, 0.8)) * vec2(1.0, 0.85)), 0.09);
			} else if (echo_mark == 2) {
				m = step(abs(mp.x), 0.18 - mp.y * 0.13) * step(0.0, mp.y) * step(mp.y, 1.35);
			} else {
				m = step(abs(mp.x + 0.02 * sin(mp.y * 9.0)), 0.025) * step(0.0, mp.y) * step(mp.y, 0.9)
						+ step(abs(mp.x - (mp.y - 0.5) * 0.6), 0.02) * step(0.5, mp.y) * step(mp.y, 0.95)
						+ step(abs(mp.x + (mp.y - 0.45) * 0.7), 0.02) * step(0.45, mp.y) * step(mp.y, 0.85);
			}
			col = mix(col, vec3(0.40, 0.38, 0.34), clamp(m, 0.0, 1.0) * 0.8);
		}
		float h = mix(0.04, 0.55, psy_entity);
		float base_y = mix(horizon, 0.05, psy_entity);
		col = mix(col, vec3(0.01), figure(uv, vec2(0.62, base_y), h));
	} else {
		vec2 c = uv - vec2(0.5, 0.5);
		col = vec3(0.05, 0.035, 0.03) + vec3(0.06, 0.04, 0.02) * smoothstep(0.6, 0.0, length(c));
		float shoulders = step(length((uv - vec2(0.5, -0.05)) * vec2(1.0, 1.6)), 0.42);
		float head = step(length((uv - vec2(0.5, 0.58)) * vec2(1.25, 1.0)), 0.17);
		vec3 skin = vec3(0.32, 0.25, 0.2);
		col = mix(col, vec3(0.03, 0.025, 0.03), shoulders);
		col = mix(col, skin * (0.7 + 0.3 * uv.y), head);
		float eye_open = smoothstep(0.05, 0.4, psy_intensity);
		float eyes = step(length((uv - vec2(0.44, 0.6)) * vec2(1.0, 3.0 / max(eye_open, 0.05))), 0.022)
				+ step(length((uv - vec2(0.56, 0.6)) * vec2(1.0, 3.0 / max(eye_open, 0.05))), 0.022);
		col = mix(col, vec3(0.01), clamp(eyes, 0.0, 1.0) * eye_open);
	}
	col *= 1.0 + brush * 0.25;
	// craquelure + dark varnish
	col *= 0.85 + 0.15 * smoothstep(0.0, 0.05, abs(psy_noise2(uv * 90.0) - 0.5));
	ALBEDO = col * 0.9;
	EMISSION = rim;
	ROUGHNESS = 0.55;
	SPECULAR = 0.35;
}
