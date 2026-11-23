// Surface for generated memories: procedural patterns plus the memory
// instability response (vertex shear, colour drift, dissolving holes).
// psy_memory_instability (0..1) is published by MemoryInstability while the
// player is inside a memory; it is 0 everywhere else.
//
// Milestone 4 deterioration channels (all 0 outside a memory):
//   psy_memory_blur    the memory loses clarity: patterns smudge and fade toward
//                      their average colour, fine noise drops out, sheen dulls
//   psy_memory_deform  architecture sags and bows in a world-space field (so
//                      walls stay watertight); it bends most high up and far
//                      away, so whatever is within reach still matches its
//                      collision
//   psy_memory_merge + psy_merge_origin (xyz = where the bedroom re-forms,
//                      w = the furthest the room reaches): on architecture
//                      (memory_architecture = 1) a front with a warm rim spreads
//                      from the origin and repaints the memory as the bedroom:
//                      damask wallpaper over a mahogany wainscot, floorboards,
//                      plaster ceilings (psy_victorian.gdshaderinc).
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/include/psy_common.gdshaderinc"
#include "res://shaders/include/psy_victorian.gdshaderinc"

global uniform float psy_memory_instability;
global uniform float psy_memory_blur;
global uniform float psy_memory_deform;
global uniform float psy_memory_merge;
global uniform vec4 psy_merge_origin;

// 1 = walls / floors / roofs of the layout (set by MemoryLayoutBuilder).
instance uniform float memory_architecture = 0.0;

uniform vec3 albedo : source_color = vec3(0.5);
uniform float roughness : hint_range(0.0, 1.0) = 0.8;
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float specular_amount : hint_range(0.0, 1.0) = 0.5;
uniform float noise_scale = 4.0;
uniform float noise_amount : hint_range(0.0, 1.0) = 0.25;
// 0 plain, 1 blocks/bricks, 2 planks, 3 tiles, 4 organic, 5 water, 6 snow, 7 stained glass,
// 8 circuit, 9 stripes, 10 terrazzo, 11 velvet, 12 checkered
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
varying vec3 world_nrm;

float memory_level() {
	return clamp(psy_memory_instability * instability_amount, 0.0, 1.0);
}

// The memory forgetting its own shape. World space and continuous.
vec3 memory_deform(vec3 wp, vec3 cam) {
	float dfm = psy_memory_deform * instability_amount;
	if (dfm <= 0.0001) {
		return wp;
	}
	float ground = cam.y - 1.6;
	float h = clamp((wp.y - ground) / 6.0, 0.0, 1.0);
	float far = smoothstep(2.0, 9.0, distance(wp.xz, cam.xz));
	float t = TIME * 0.06;
	// Ceilings and roofs sag in slow troughs.
	float sag = (0.5 + 0.5 * sin(wp.x * 0.33 + t * 1.3)) * (0.5 + 0.5 * cos(wp.z * 0.29 - t));
	wp.y -= dfm * 0.85 * h * h * sag * mix(0.35, 1.0, far);
	// Walls and columns bow outward at mid-height.
	vec2 bow = vec2(psy_noise3(vec3(wp.zy * 0.18, t)) - 0.5, psy_noise3(vec3(wp.xy * 0.18, -t + 7.0)) - 0.5);
	wp.xz += bow * dfm * 1.1 * sin(h * 3.14159) * far;
	// The ground rolls, but not under your feet.
	wp.y += dfm * 0.22 * far * sin(wp.x * 0.45 + TIME * 0.3) * sin(wp.z * 0.4 - TIME * 0.24);
	return wp;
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
	VERTEX += NORMAL * n * pow(lvl, 1.5) * 0.22 * psy_motion_scale;
	VERTEX.x += sin(wp.y * 1.7 + TIME * 1.3) * pow(lvl, 2.0) * 0.06 * psy_motion_scale;
	vec3 moved = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 bent = memory_deform(moved, CAMERA_POSITION_WORLD);
	VERTEX += inverse(mat3(MODEL_MATRIX)) * (bent - moved);
	world_pos = bent;
	world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

vec2 tri_uv(vec3 p, vec3 n) {
	vec3 a = abs(n);
	if (a.y > a.x && a.y > a.z) return p.xz;
	if (a.x > a.z) return p.zy;
	return p.xy;
}

void fragment() {
	float lvl = memory_level();
	float blur = clamp(psy_memory_blur, 0.0, 1.0);
	vec2 uv = tri_uv(obj_pos, obj_normal) * pattern_scale;
	// Subtle drift as if remembered slightly wrong, while keeping crisp form.
	uv += (vec2(psy_noise2(uv * 0.6 + vec2(TIME * 0.03, 0.0)), psy_noise2(uv * 0.6 + vec2(4.1, TIME * 0.02))) - 0.5) * blur * 0.16;
	float n = mix(psy_fbm3(obj_pos * noise_scale), psy_noise3(obj_pos * noise_scale * 0.5), blur * 0.55);
	vec3 col = albedo * (1.0 - noise_amount * n);
	float rough = roughness + (n - 0.5) * 0.15;
	vec3 emit = emission_color * emission_energy;
	// Edge softness of every pattern line grows slightly with blur without washing out.
	float soft = 0.004 + blur * 0.045;
	float bump_h = (n - 0.5) * noise_amount * 0.45;
	float bump_weight = 0.18;

	if (pattern == 1) {
		vec2 b = uv * vec2(1.6, 3.2);
		b.x += step(1.0, mod(floor(b.y), 2.0)) * 0.5;
		vec2 f = fract(b);
		float mortar = (1.0 - smoothstep(0.04, 0.04 + soft, f.x)) + (1.0 - smoothstep(0.07, 0.07 + soft, f.y));
		float h = psy_hash12(floor(b));
		col *= 0.8 + 0.35 * h * (1.0 - blur * 0.7);
		col = mix(col, pattern_color, clamp(mortar, 0.0, 1.0) * (1.0 - blur * 0.6));
		bump_h = 0.25 + 0.15 * h - clamp(mortar, 0.0, 1.0) * 0.65 + (n - 0.5) * 0.12;
		bump_weight = 0.32;
	} else if (pattern == 2) {
		vec2 b = uv * vec2(0.6, 4.0);
		float seam = 1.0 - smoothstep(0.05, 0.05 + soft, fract(b.y));
		float grain = psy_noise2(vec2(b.x * 18.0, floor(b.y) * 7.0));
		col *= 0.75 + (0.4 * grain + 0.2 * psy_hash12(vec2(floor(b.y), 3.0))) * (1.0 - blur * 0.7);
		col = mix(col, pattern_color, seam * (1.0 - blur * 0.6));
		bump_h = 0.15 + 0.12 * grain - seam * 0.55;
		bump_weight = 0.26;
	} else if (pattern == 3) {
		vec2 f = fract(uv * 1.4);
		float grout = (1.0 - smoothstep(0.04, 0.04 + soft, f.x)) + (1.0 - smoothstep(0.04, 0.04 + soft, f.y));
		col *= 0.85 + 0.3 * psy_hash12(floor(uv * 1.4)) * (1.0 - blur * 0.7);
		col = mix(col, pattern_color, clamp(grout, 0.0, 1.0) * (1.0 - blur * 0.6));
		rough *= 0.7;
		bump_h = 0.18 - clamp(grout, 0.0, 1.0) * 0.48;
		bump_weight = 0.24;
	} else if (pattern == 4) {
		float patches = psy_fbm2(uv * 0.35);
		col = mix(col, pattern_color, smoothstep(0.4 - blur * 0.2, 0.75 + blur * 0.2, patches));
		bump_h = patches * 0.35 + (n - 0.5) * 0.25;
		bump_weight = 0.28;
	} else if (pattern == 5) {
		float r = psy_noise2(world_pos.xz * 1.5 + vec2(TIME * 0.3, TIME * 0.2));
		col *= 0.7 + 0.4 * r;
		rough = 0.03 + 0.05 * r;
		bump_h = r * 0.35;
		bump_weight = 0.22;
	} else if (pattern == 6) {
		float sparkle = step(0.985, psy_hash12(floor(world_pos.xz * 40.0))) * (1.0 - blur);
		col += vec3(sparkle) * 0.5;
		col *= 0.9 + 0.1 * psy_fbm2(uv * 0.5);
		bump_h = psy_fbm2(uv * 0.7) * 0.22;
	} else if (pattern == 7) {
		vec2 cell = floor(uv * 3.0);
		vec2 f = fract(uv * 3.0);
		float lead = (1.0 - smoothstep(0.08, 0.08 + soft, f.x)) + (1.0 - smoothstep(0.08, 0.08 + soft, f.y));
		float h = psy_hash12(cell);
		vec3 glass = albedo * (0.55 + 0.9 * h);
		glass = mix(glass, glass.gbr, step(0.7, h) * 0.6);
		col = mix(glass, vec3(0.02), clamp(lead, 0.0, 1.0));
		emit = col * emission_energy;
		bump_h = clamp(lead, 0.0, 1.0) * 0.45 + 0.06 * h;
		bump_weight = 0.24;
	} else if (pattern == 8) {
		vec2 cell = floor(uv * 2.2);
		vec2 f = fract(uv * 2.2);
		float trace = (1.0 - smoothstep(0.06, 0.06 + soft, abs(f.x - 0.5))) * step(0.45, psy_hash12(cell))
				+ (1.0 - smoothstep(0.06, 0.06 + soft, abs(f.y - 0.5))) * step(0.45, psy_hash12(cell + 13.7));
		float node_dot = 1.0 - smoothstep(0.11, 0.14 + soft, length(f - 0.5));
		float mask = clamp(max(trace, node_dot) * (1.0 - blur * 0.45), 0.0, 1.0);
		col = mix(col, pattern_color, mask * 0.8);
		emit += pattern_color * mask * 0.45 + emission_color * emission_energy;
		bump_h = mask * 0.38;
		bump_weight = 0.22;
	} else if (pattern == 9) {
		float stripe = smoothstep(0.48 - soft, 0.52 + soft, fract(uv.x * 1.8));
		col = mix(col, pattern_color, stripe * (1.0 - blur * 0.45));
		bump_h = stripe * 0.10;
	} else if (pattern == 10) {
		vec2 q = uv * 3.5;
		float fleck_a = step(0.84, psy_hash12(floor(q)));
		float fleck_b = step(0.86, psy_hash12(floor(q * 1.7 + 4.3)));
		col = mix(col, pattern_color, fleck_a * 0.7 * (1.0 - blur * 0.5));
		col = mix(col, col * 1.45 + vec3(0.08), fleck_b * 0.5 * (1.0 - blur * 0.5));
		rough *= 0.65;
	} else if (pattern == 11) {
		float weave = sin(uv.x * 28.0) * sin(uv.y * 28.0) * 0.08;
		float fresnelish = pow(1.0 - abs(dot(normalize(world_nrm), vec3(0.0, 1.0, 0.0))), 1.5);
		col = mix(col * (1.0 + weave), pattern_color, 0.25 * fresnelish * (1.0 - blur * 0.4));
		rough = 0.92;
		bump_h = weave * 0.6;
	} else if (pattern == 12) {
		vec2 c = floor(uv * 1.2);
		float chk = mod(c.x + c.y, 2.0);
		col = mix(col, pattern_color, chk * (1.0 - blur * 0.4));
		float grout = (1.0 - smoothstep(0.02, 0.02 + soft, fract(uv.x * 1.2)))
				+ (1.0 - smoothstep(0.02, 0.02 + soft, fract(uv.y * 1.2)));
		col = mix(col, col * 0.55, clamp(grout, 0.0, 1.0) * 0.5);
		rough *= 0.6;
		bump_h = 0.14 - clamp(grout, 0.0, 1.0) * 0.35;
		bump_weight = 0.20;
	}
	// Surface-gradient procedural bump perturbation for physical relief under point/sun lights.
	vec3 dpdx = dFdx(VERTEX);
	vec3 dpdy = dFdy(VERTEX);
	float dhdx = dFdx(bump_h);
	float dhdy = dFdy(bump_h);
	vec3 r1 = cross(dpdy, NORMAL);
	vec3 r2 = cross(NORMAL, dpdx);
	float det = dot(dpdx, r1);
	if (abs(det) > 1e-8) {
		vec3 surf_grad = sign(det) * (dhdx * r1 + dhdy * r2);
		float g_len = length(surf_grad);
		float max_g = abs(det) * 1.6;
		if (g_len > max_g && g_len > 1e-8) {
			surf_grad *= max_g / g_len;
		}
		float k_bump = bump_weight * (1.0 - blur * 0.65);
		NORMAL = normalize(abs(det) * NORMAL - k_bump * surf_grad);
	}
	// Losing clarity subtly: soften contrast without flattening geometry detail to mud.
	col = mix(col, albedo * (1.0 - noise_amount * 0.5), blur * 0.30);
	rough = mix(rough, 0.90, blur * 0.40);
	float spec = specular_amount * (1.0 - blur * 0.35);

	// Instability: colour drifts toward a bleached sepia and slowly hue-cycles.
	float drift = smoothstep(0.1, 1.0, lvl);
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	vec3 sepia = vec3(lum * 1.15, lum * 1.0, lum * 0.82);
	vec3 shifted = mix(col, col.brg, 0.5 + 0.5 * sin(TIME * 0.3 + world_pos.x * 0.2 + world_pos.z * 0.15));
	col = mix(col, mix(sepia, shifted, 0.35), drift * 0.75 * psy_distortion_scale);

	// The bedroom re-forming in the memory's architecture.
	float merged = 0.0;
	if (memory_architecture > 0.5 && psy_memory_merge > 0.001) {
		float d = distance(world_pos.xz, psy_merge_origin.xz);
		float front = psy_memory_merge * psy_merge_origin.w;
		float edge = d + (psy_fbm2(world_pos.xz * 0.6 + world_pos.y * 0.3) - 0.5) * 2.4;
		merged = 1.0 - smoothstep(front - 0.5, front + 0.5, edge);
		if (merged > 0.001) {
			vec3 nrm = normalize(world_nrm);
			vec3 room;
			float room_rough;
			float y = world_pos.y - psy_merge_origin.y;
			if (nrm.y > 0.6) {
				float gap;
				float streak;
				room = victorian_floorboards(world_pos, VICTORIAN_FLOOR_DARK, VICTORIAN_FLOOR_LIGHT, 0.16, 0.0, gap, streak);
				room *= mix(0.25, 1.0, gap);
				room_rough = mix(0.9, 0.42 + streak * 0.1, gap);
			} else if (nrm.y < -0.6) {
				room = VICTORIAN_PLASTER * (0.75 + 0.3 * psy_fbm3(world_pos * 2.0));
				room_rough = 0.95;
			} else if (y < 0.85) {
				room = victorian_mahogany(world_pos, nrm);
				float rail = 1.0 - smoothstep(0.0, 0.02, abs(y - 0.84));
				room *= 1.0 + rail * 0.6;
				room_rough = 0.45;
			} else {
				room = victorian_wallpaper(world_pos, nrm, 0.0);
				float rail = 1.0 - smoothstep(0.0, 0.015, abs(y - 2.75));
				room = mix(room, VICTORIAN_MAHOGANY_LIGHT, rail);
				room *= mix(0.55, 1.0, smoothstep(0.85, 1.6, y));
				room_rough = 0.85;
			}
			col = mix(col, room, merged);
			rough = mix(rough, room_rough, merged);
			spec = mix(spec, 0.35, merged);
			// A thin ember line where the two places meet.
			float rim = smoothstep(0.35, 0.0, abs(edge - front)) * (1.0 - merged * 0.5);
			emit += vec3(1.0, 0.5, 0.18) * rim * 0.9 * (1.0 - psy_flash_safe * 0.3);
		}
	}

	// Dissolve: holes open in the memory once it is badly unstable. The parts
	// already given over to the bedroom hold.
	if (lvl > 0.5) {
		float dsl = psy_fbm3(world_pos * 0.9 + vec3(0.0, TIME * 0.04, 0.0));
		float threshold = (lvl - 0.5) * 0.55 * (1.0 - merged);
		if (dsl < threshold) {
			discard;
		}
		float rim = 1.0 - smoothstep(threshold, threshold + 0.035, dsl);
		emit += vec3(0.85, 0.8, 0.7) * rim * 1.5 * step(0.001, threshold);
	}

	ALBEDO = col;
	ROUGHNESS = clamp(rough, 0.0, 1.0);
	METALLIC = metallic * (1.0 - merged);
	SPECULAR = spec;
	EMISSION = emit;
}
