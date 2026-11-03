// Wind-driven prairie grass for MultiMesh blades (blade mesh is 1 unit tall,
// instances are rotated around Y and uniformly scaled).
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform vec3 base_color : source_color = vec3(0.07, 0.08, 0.035);
uniform vec3 tip_color : source_color = vec3(0.38, 0.36, 0.2);
uniform vec3 dry_color : source_color = vec3(0.46, 0.39, 0.24);
uniform vec2 wind_dir = vec2(0.92, 0.38);

varying float hgt;
varying float variation;

void vertex() {
	vec3 inst = MODEL_MATRIX[3].xyz;
	float h = VERTEX.y;
	hgt = h;
	variation = psy_hash12(inst.xz);
	vec2 wd = normalize(wind_dir);
	float speed = 0.5 + psy_wind;
	float gust = psy_fbm2(inst.xz * 0.035 - wd * TIME * 0.9 * speed);
	float wave = sin(dot(inst.xz, wd) * 0.3 - TIME * (1.6 + psy_wind * 2.2) + variation * 2.0);
	float strength = psy_wind * (0.25 + 0.75 * gust) + wave * 0.1 * (0.3 + psy_wind);
	strength += psy_ending * 0.6 * sin(TIME * 6.0 + inst.x);
	float bend = strength * h * h;
	// world wind -> instance-local space (rotation * uniform scale)
	mat3 m = mat3(MODEL_MATRIX);
	float s2 = max(dot(m[0], m[0]), 0.0001);
	vec3 wl = transpose(m) * vec3(wd.x, 0.0, wd.y) / s2 * length(m[0]);
	VERTEX += wl * bend * 0.65;
	VERTEX.y -= bend * bend * 0.18;
	VERTEX.x += sin(TIME * 7.0 + variation * 30.0) * 0.025 * h * (0.3 + psy_wind);
	NORMAL = normalize(mix(NORMAL, vec3(0.0, 1.0, 0.0), 0.55));
}

void fragment() {
	vec3 tip = mix(tip_color, dry_color, variation);
	vec3 col = mix(base_color, tip, smoothstep(0.0, 1.0, hgt));
	col *= 0.8 + 0.4 * variation;
	ALBEDO = col;
	ROUGHNESS = 0.85;
	SPECULAR = 0.2;
	BACKLIGHT = col * 0.35;
	AO = mix(0.35, 1.0, hgt);
	AO_LIGHT_AFFECT = 0.5;
}
