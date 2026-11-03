// Animated storm sky: drifting fbm clouds thicken with psy_storm, the storm
// front sits toward storm_dir, lightning (psy_lightning) lights the clouds.
shader_type sky;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform vec3 zenith_color : source_color = vec3(0.04, 0.045, 0.055);
uniform vec3 horizon_color : source_color = vec3(0.24, 0.26, 0.24);
uniform vec3 storm_color : source_color = vec3(0.05, 0.055, 0.065);
uniform vec3 ground_color : source_color = vec3(0.08, 0.08, 0.07);
uniform vec3 storm_dir = vec3(-1.0, 0.0, 0.25);
uniform vec3 flash_dir = vec3(-1.0, 0.25, 0.1);

void sky() {
	vec3 d = EYEDIR;
	vec3 col = mix(horizon_color, zenith_color, pow(clamp(d.y, 0.0, 1.0), 0.45));
	if (d.y > -0.08) {
		vec2 uv = d.xz / (max(d.y, 0.0) + 0.12);
		float t = TIME * 0.012 * (1.0 + psy_wind);
		float n = psy_fbm2(uv * 0.9 + vec2(t * 2.0, t * 0.7));
		float n2 = psy_fbm2(uv * 2.6 - vec2(t * 3.1, -t * 1.3));
		vec3 flat_dir = normalize(vec3(d.x, 0.0, d.z) + vec3(0.0001));
		float stormside = dot(flat_dir, normalize(storm_dir)) * 0.5 + 0.5;
		float cover = 0.42 - psy_storm * 0.3 - stormside * 0.18;
		float density = smoothstep(cover, cover + 0.22, n * 0.7 + n2 * 0.3);
		vec3 cloud = mix(horizon_color * 0.75, storm_color, clamp(stormside * 0.6 + psy_storm * 0.5, 0.0, 1.0));
		cloud *= 0.45 + 0.9 * n2;
		// brighter, ragged cloud bellies away from the storm front
		cloud += horizon_color * 0.35 * smoothstep(0.55, 0.8, n2) * (1.0 - stormside);
		col = mix(col, cloud, density * smoothstep(-0.08, 0.08, d.y));
		float fl = pow(max(dot(d, normalize(flash_dir)), 0.0), 5.0);
		col += vec3(0.65, 0.72, 0.95) * psy_lightning * (fl * 1.8 + 0.12) * (0.4 + density);
		col = mix(col, horizon_color * 0.8, smoothstep(0.04, -0.08, d.y));
	} else {
		col = ground_color;
	}
	col *= 1.0 - psy_ending * 0.5;
	col = mix(col, col * vec3(1.4, 0.4, 0.35), psy_ending * 0.6);
	COLOR = col;
}
