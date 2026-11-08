// Game-related overture shader before the title screen:
//   Phase A (prairie_stage == 0): A brass wristwatch dial in the void ticks
//     and then winds backward as concentric psychedelic rings ripple outward.
//   Phase B (prairie_stage 1..3): Each blink flashes to the stormy prairie,
//     where the silhouette in the grass jumps from the distant horizon (1) ->
//     mid-field (2) -> right in front of your eyes (3) before you wake in the
//     Victorian bedroom.
shader_type canvas_item;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform float watch_reveal : hint_range(0.0, 1.0) = 0.0;
uniform float watch_angle = 0.0;
uniform float watch_warp : hint_range(0.0, 1.0) = 0.0;
uniform int prairie_stage = 0;
uniform float lightning : hint_range(0.0, 1.0) = 0.0;
uniform float fade : hint_range(0.0, 1.0) = 1.0;

float sd_segment(vec2 p, vec2 a, vec2 b) {
	vec2 pa = p - a, ba = b - a;
	float h = clamp(dot(pa, ba) / max(dot(ba, ba), 0.00001), 0.0, 1.0);
	return length(pa - ba * h);
}

float entity_silhouette(vec2 p, float scale, float t) {
	vec2 q = p / max(scale, 0.001);
	// Slight unnatural head/shoulder sway
	q.x += sin(t * 2.1 + q.y * 2.5) * 0.018 * psy_motion_scale;
	// Head
	vec2 head_c = vec2(sin(t * 1.7) * 0.02, -0.52);
	float head = length((q - head_c) * vec2(1.15, 0.92)) - 0.115;
	// Neck & gaunt torso/coat
	float neck = sd_segment(q, head_c + vec2(0.0, 0.08), vec2(0.0, -0.34)) - 0.045;
	vec2 sh_p = q - vec2(0.0, 0.05);
	float w = mix(0.22, 0.34, smoothstep(-0.36, 0.55, q.y));
	w *= smoothstep(-0.40, -0.28, q.y);
	float torso = max(abs(sh_p.x) - w, max(-0.36 - q.y, q.y - 0.65));
	// Long hanging arms
	float arm_l = sd_segment(q, vec2(-0.20, -0.28), vec2(-0.27 + sin(t * 1.3) * 0.02, 0.32)) - 0.042;
	float arm_r = sd_segment(q, vec2(0.20, -0.28), vec2(0.27 - sin(t * 1.5) * 0.02, 0.32)) - 0.042;
	float d = min(min(head, neck), min(torso, min(arm_l, arm_r)));
	return 1.0 - smoothstep(-0.012, 0.018, d);
}

float entity_eyes(vec2 p, float scale, float t) {
	vec2 q = p / max(scale, 0.001);
	q.x += sin(t * 2.1 + q.y * 2.5) * 0.018 * psy_motion_scale;
	vec2 head_c = vec2(sin(t * 1.7) * 0.02, -0.52);
	float el = length((q - (head_c + vec2(-0.042, -0.008))) * vec2(1.0, 1.45));
	float er = length((q - (head_c + vec2(0.042, -0.008))) * vec2(1.0, 1.45));
	return exp(-min(el, er) * 65.0);
}

vec3 render_watch(vec2 p, float reveal, float angle, float warp) {
	float r = length(p);
	float a = atan(p.x, -p.y);
	vec3 brass = vec3(0.86, 0.64, 0.36);
	vec3 ember = vec3(0.92, 0.38, 0.18);
	vec3 bone = vec3(0.94, 0.90, 0.82);

	// Psychedelic spiral/lattice wake around the dial as it winds backward
	float spiral = psy_form_spiral(p * 2.4, 6.0, -angle * 0.35);
	float lattice = psy_form_lattice(p * 3.8 + vec2(0.0, TIME * 0.08), 0.06);
	float field = (spiral * 0.65 + lattice * 0.35) * warp * exp(-r * 2.6) * smoothstep(0.14, 0.28, r);
	vec3 col = mix(ember * 0.45, vec3(0.25, 0.55, 0.72) * 0.5, 0.5 + 0.5 * sin(r * 18.0 - angle)) * field;

	// Outer and inner bezel rings
	float outer_ring = exp(-abs(r - 0.265) * 180.0);
	float inner_ring = exp(-abs(r - 0.242) * 240.0);
	// Crown at 12 o'clock
	float crown = (1.0 - smoothstep(0.016, 0.022, abs(p.x)))
		* smoothstep(-0.305, -0.298, p.y) * (1.0 - smoothstep(-0.272, -0.265, p.y));

	// 12 hour markers and 60 minute ticks
	float h_ang = mod(a + 3.14159265 / 12.0, 3.14159265 / 6.0) - 3.14159265 / 12.0;
	float m_ang = mod(a + 3.14159265 / 60.0, 3.14159265 / 30.0) - 3.14159265 / 60.0;
	float h_tick = (1.0 - smoothstep(0.0025, 0.0055, abs(h_ang) * r))
		* smoothstep(0.198, 0.202, r) * (1.0 - smoothstep(0.232, 0.236, r));
	float m_tick = (1.0 - smoothstep(0.0014, 0.0032, abs(m_ang) * r))
		* smoothstep(0.220, 0.223, r) * (1.0 - smoothstep(0.233, 0.236, r));

	// Minute and hour hands
	vec2 min_dir = vec2(sin(angle), -cos(angle));
	vec2 hr_dir = vec2(sin(angle / 12.0 - 0.8), -cos(angle / 12.0 - 0.8));
	float min_hand = 1.0 - smoothstep(0.0028, 0.0058, sd_segment(p, -min_dir * 0.032, min_dir * 0.195));
	float hr_hand = 1.0 - smoothstep(0.0042, 0.0075, sd_segment(p, -hr_dir * 0.024, hr_dir * 0.132));
	float pivot = 1.0 - smoothstep(0.008, 0.012, r);

	// Motion trail behind the minute hand when winding fast
	float trail_ang = mod(a - angle + 6.2831853, 6.2831853);
	float hand_trail = exp(-trail_ang * 3.5) * smoothstep(0.02, 0.19, r) * (1.0 - smoothstep(0.19, 0.21, r)) * warp * 0.55;

	col += brass * (outer_ring * 0.95 + inner_ring * 0.65 + crown * 0.75 + m_tick * 0.45);
	col += bone * (h_tick * 0.9 + min_hand + hr_hand * 0.92);
	col += ember * (pivot + hand_trail + outer_ring * warp * 0.6);
	return col * reveal;
}

vec3 render_prairie(vec2 uv, vec2 p, int stage, float flash, float warp, float angle) {
	float t = TIME;
	float safe_flash = flash * mix(0.42, 1.0, psy_flash_safe);
	// Horizon drops slightly as the figure looms closer
	float horizon = stage == 1 ? 0.62 : (stage == 2 ? 0.66 : 0.74);

	// Storm sky with boiling clouds and forked lightning
	vec2 sky_uv = vec2(p.x * 1.4, uv.y * 2.2);
	float clouds = psy_fbm2(sky_uv * 2.6 + vec2(t * 0.08, -t * 0.03));
	vec3 sky_dark = vec3(0.02, 0.025, 0.04);
	vec3 sky_lit = vec3(0.36, 0.42, 0.54);
	vec3 sky = mix(sky_dark, sky_lit, clouds * (0.28 + 0.72 * safe_flash));

	// Lightning bolt in the distance (stages 1 & 2)
	float bolt_x = 0.24 * (stage == 1 ? 1.0 : -0.85) + (psy_fbm2(vec2(uv.y * 9.0, float(stage) * 3.1)) - 0.5) * 0.14;
	float bolt = exp(-abs(p.x - bolt_x) * 95.0) * smoothstep(horizon, 0.05, uv.y) * safe_flash;
	sky += vec3(0.75, 0.82, 0.98) * bolt * 1.2;

	// Prairie ground & wind-whipped grass blades
	float ground_mask = smoothstep(horizon - 0.015, horizon + 0.015, uv.y);
	float wind_bend = (uv.y - horizon) * (0.35 + 0.25 * sin(t * 2.4 + p.x * 3.0)) * psy_motion_scale;
	float blade_noise = psy_fbm2(vec2((p.x + wind_bend) * 42.0, uv.y * 8.0));
	float blades = smoothstep(0.46, 0.68, blade_noise) * smoothstep(horizon + 0.14, horizon - 0.03, uv.y);
	vec3 ground = vec3(0.012, 0.014, 0.018) + vec3(0.06, 0.07, 0.09) * safe_flash * (1.0 - ground_mask * 0.7);

	vec3 scene = mix(sky, ground, ground_mask);
	scene *= 1.0 - blades * 0.82;

	// Ghostly watch dial burned into the storm sky behind the entity
	vec3 ghost_watch = render_watch(p, 0.32, angle, warp);
	scene += ghost_watch * (1.0 - ground_mask * 0.6);

	// The approaching entity silhouette (zooming in on the entity's face rather than torso)
	float scale = stage == 1 ? 0.22 : (stage == 2 ? 0.68 : 1.85);
	float head_screen_y = stage == 1 ? -0.04 : (stage == 2 ? -0.06 : -0.02);
	vec2 ep = p - vec2(0.0, head_screen_y + 0.52 * scale);
	// Chromatic split on the silhouette in stages 2 & 3
	float split = (stage == 3 ? 0.012 : 0.004) * psy_distortion_scale;
	float sil_r = entity_silhouette(ep + vec2(split, 0.0), scale, t);
	float sil_g = entity_silhouette(ep, scale, t);
	float sil_b = entity_silhouette(ep - vec2(split, 0.0), scale, t);
	float eyes = entity_eyes(ep, scale, t);

	// Rim-light around the silhouette during lightning
	float rim = clamp(max(sil_r, sil_b) - sil_g, 0.0, 1.0);
	scene *= 1.0 - sil_g * 0.97;
	scene += vec3(0.75, 0.22, 0.16) * rim * (0.45 + 0.55 * safe_flash);
	if (stage >= 2) {
		float eye_str = stage == 3 ? 1.15 : 0.45;
		scene += vec3(0.95, 0.88, 0.78) * eyes * eye_str;
	}

	// Slanting rain streaks
	vec2 rain_uv = vec2(p.x * 28.0 + uv.y * 6.0 + t * 4.5, uv.y * 5.0 - t * 14.0);
	float rain = smoothstep(0.78, 0.92, psy_hash12(floor(rain_uv))) * 0.12 * (0.4 + 0.6 * safe_flash);
	scene += vec3(0.55, 0.62, 0.75) * rain;

	return scene;
}

void fragment() {
	vec2 uv = UV;
	float aspect = (1.0 / SCREEN_PIXEL_SIZE.x) / max(1.0 / SCREEN_PIXEL_SIZE.y, 1.0);
	vec2 p = (uv - 0.5) * vec2(aspect, 1.0);
	if (watch_warp > 0.001) {
		float r = length(p);
		p += normalize(p + vec2(0.0001)) * sin(r * 24.0 - TIME * 5.0) * 0.006 * watch_warp * psy_motion_scale;
	}

	vec3 col = vec3(0.0);
	if (prairie_stage <= 0) {
		col = render_watch(p, watch_reveal, watch_angle, watch_warp);
	} else {
		col = render_prairie(uv, p, prairie_stage, lightning, watch_warp, watch_angle);
	}

	// Heavy vignette and film grain
	col *= 1.0 - smoothstep(0.28, 0.92, length(p)) * 0.85;
	float n = psy_hash12(uv * vec2(1920.0, 1080.0) + fract(TIME * 37.0) * 100.0) - 0.5;
	col += n * 0.035;
	col *= fade;
	COLOR = vec4(max(col, vec3(0.0)), 1.0);
}
