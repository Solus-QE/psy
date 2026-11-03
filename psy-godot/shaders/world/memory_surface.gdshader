// Surface for generated memories: procedural patterns plus the memory
// instability response (vertex shear, colour drift, dissolving holes).
// psy_memory_instability (0..1) is published by MemoryInstability while the
// player is inside a memory; it is 0 everywhere else.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/include/psy_common.gdshaderinc"

global uniform float psy_memory_instability;

uniform vec3 albedo : source_color = vec3(0.5);
uniform float roughness : hint_range(0.0, 1.0) = 0.8;
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float specular_amount : hint_range(0.0, 1.0) = 0.5;
uniform float noise_scale = 4.0;
uniform float noise_amount : hint_range(0.0, 1.0) = 0.25;
// 0 plain, 1 blocks/bricks, 2 planks, 3 tiles, 4 organic, 5 water, 6 snow, 7 stained glass
uniform int pattern = 0;
uniform float pattern_scale = 1.0;
uniform vec3 pattern_color : source_color = vec3(0.1);
uniform vec3 emission_color : source_color = vec3(0.0);
uniform float emission_energy = 0.0;
uniform float breathe_amount = 0.01;
uniform float instability_amount = 1.0;

varying vec3 obj_pos;
varying vec3 obj_normal;
varying vec3 world_pos;

float memory_level() {
	return clamp(psy_memory_instability * instability_amount, 0.0, 1.0);
}

void vertex() {
	obj_pos = VERTEX;
	obj_normal = NORMAL;
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float lvl = memory_level();
	if (pattern == 5) {
		VERTEX.y += (sin(wp.x * 0.7 + TIME * 0.9) + sin(wp.z * 0.5 - TIME * 0.6)) * 0.04;
	}
	VERTEX = psy_breathe_model(VERTEX, MODEL_MATRIX[3].xyz, breathe_amount);
	// Shear: whole faces slide as the memory forgets its own shape.
	float n = psy_noise3(wp * 0.35 + vec3(0.0, TIME * 0.25, 0.0)) - 0.5;
	VERTEX += NORMAL * n * pow(lvl, 1.5) * 0.22;
	VERTEX.x += sin(wp.y * 1.7 + TIME * 1.3) * pow(lvl, 2.0) * 0.06;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec2 tri_uv(vec3 p, vec3 n) {
	vec3 a = abs(n);
	if (a.y > a.x && a.y > a.z) return p.xz;
	if (a.x > a.z) return p.zy;
	return p.xy;
}

void fragment() {
	float lvl = memory_level();
	vec2 uv = tri_uv(obj_pos, obj_normal) * pattern_scale;
	float n = psy_fbm3(obj_pos * noise_scale);
	vec3 col = albedo * (1.0 - noise_amount * n);
	float rough = roughness + (n - 0.5) * 0.15;
	vec3 emit = emission_color * emission_energy;

	if (pattern == 1) {
		vec2 b = uv * vec2(1.6, 3.2);
		b.x += step(1.0, mod(floor(b.y), 2.0)) * 0.5;
		vec2 f = fract(b);
		float mortar = step(f.x, 0.04) + step(f.y, 0.07);
		float h = psy_hash12(floor(b));
		col *= 0.8 + 0.35 * h;
		col = mix(col, pattern_color, clamp(mortar, 0.0, 1.0));
	} else if (pattern == 2) {
		vec2 b = uv * vec2(0.6, 4.0);
		float seam = step(fract(b.y), 0.05);
		float grain = psy_noise2(vec2(b.x * 18.0, floor(b.y) * 7.0));
		col *= 0.75 + 0.4 * grain + 0.2 * psy_hash12(vec2(floor(b.y), 3.0));
		col = mix(col, pattern_color, seam);
	} else if (pattern == 3) {
		vec2 f = fract(uv * 1.4);
		float grout = step(f.x, 0.04) + step(f.y, 0.04);
		col *= 0.85 + 0.3 * psy_hash12(floor(uv * 1.4));
		col = mix(col, pattern_color, clamp(grout, 0.0, 1.0));
		rough *= 0.7;
	} else if (pattern == 4) {
		float patches = psy_fbm2(uv * 0.35);
		col = mix(col, pattern_color, smoothstep(0.4, 0.75, patches));
	} else if (pattern == 5) {
		float r = psy_noise2(world_pos.xz * 1.5 + vec2(TIME * 0.3, TIME * 0.2));
		col *= 0.7 + 0.4 * r;
		rough = 0.03 + 0.05 * r;
	} else if (pattern == 6) {
		float sparkle = step(0.985, psy_hash12(floor(world_pos.xz * 40.0)));
		col += vec3(sparkle) * 0.5;
		col *= 0.9 + 0.1 * psy_fbm2(uv * 0.5);
	} else if (pattern == 7) {
		vec2 cell = floor(uv * 3.0);
		vec2 f = fract(uv * 3.0);
		float lead = step(f.x, 0.08) + step(f.y, 0.08);
		float h = psy_hash12(cell);
		vec3 glass = albedo * (0.55 + 0.9 * h);
		glass = mix(glass, glass.gbr, step(0.7, h) * 0.6);
		col = mix(glass, vec3(0.02), clamp(lead, 0.0, 1.0));
		emit = col * emission_energy;
	}

	// Instability: colour drifts toward a bleached sepia and slowly hue-cycles.
	float drift = smoothstep(0.1, 1.0, lvl);
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	vec3 sepia = vec3(lum * 1.15, lum * 1.0, lum * 0.82);
	vec3 shifted = mix(col, col.brg, 0.5 + 0.5 * sin(TIME * 0.3 + world_pos.x * 0.2 + world_pos.z * 0.15));
	col = mix(col, mix(sepia, shifted, 0.35), drift * 0.75);

	// Dissolve: holes open in the memory once it is badly unstable.
	if (lvl > 0.5) {
		float d = psy_fbm3(world_pos * 0.9 + vec3(0.0, TIME * 0.04, 0.0));
		float threshold = (lvl - 0.5) * 0.55;
		if (d < threshold) {
			discard;
		}
		float rim = 1.0 - smoothstep(threshold, threshold + 0.035, d);
		emit += vec3(0.85, 0.8, 0.7) * rim * 1.5;
	}

	ALBEDO = col;
	ROUGHNESS = clamp(rough, 0.0, 1.0);
	METALLIC = metallic;
	SPECULAR = specular_amount;
	EMISSION = emit;
}
