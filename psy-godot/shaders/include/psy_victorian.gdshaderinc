// The Victorian room's surface patterns as functions, shared by the room's own
// shaders (wallpaper, floorboards) and by memory_surface.gdshader, which
// paints them onto a generated memory as the bedroom merges into it.
// Include after psy_common.gdshaderinc.

const vec3 VICTORIAN_PAPER_BASE = vec3(0.16, 0.20, 0.15);
const vec3 VICTORIAN_PAPER_MOTIF = vec3(0.30, 0.27, 0.16);
const vec3 VICTORIAN_PAPER_STRIPE = vec3(0.11, 0.14, 0.10);
const vec3 VICTORIAN_FLOOR_DARK = vec3(0.07, 0.035, 0.018);
const vec3 VICTORIAN_FLOOR_LIGHT = vec3(0.24, 0.12, 0.06);
const vec3 VICTORIAN_MAHOGANY_DARK = vec3(0.07, 0.025, 0.015);
const vec3 VICTORIAN_MAHOGANY_LIGHT = vec3(0.24, 0.09, 0.04);
const vec3 VICTORIAN_PLASTER = vec3(0.42, 0.38, 0.32);

// Damask wallpaper at wall coordinates (u along the wall, v = height).
// `fold` 0..1: the motifs fold into a slowly turning kaleidoscope and a faint
// moiré lattice drifts over them (psy_fx_pattern). 0 = the plain paper.
vec3 victorian_damask(float u, float v, vec3 base, vec3 motif_c, vec3 stripe_c, float fold) {
	vec2 cell = vec2(u / 0.26, v / 0.34);
	cell.x += 0.5 * mod(floor(cell.y), 2.0);
	vec2 id = floor(cell);
	vec2 f = fract(cell) - 0.5;
	float ang = atan(f.y, f.x);
	if (fold > 0.001) {
		float dir = mod(id.x + id.y, 2.0) * 2.0 - 1.0;
		float spin = (TIME * 0.12 + psy_hash12(id) * 6.28) * dir * fold;
		float seg = 6.2831 / 6.0;
		float k = abs(mod(ang + spin, seg) - seg * 0.5);
		ang = mix(ang, k * 4.0, fold * 0.7);
	}
	float r = length(f * vec2(1.0, 0.75));
	float bloom = 1.0 + 0.16 * fold * sin(psy_breath_phase + psy_hash12(id + 3.1) * 6.28);
	float petal = (0.2 + 0.07 * cos(ang * 4.0) + 0.03 * cos(ang * 8.0)) * bloom;
	float motif = smoothstep(petal + 0.015, petal, r) * (1.0 - smoothstep(0.07, 0.05, r) * 0.6);
	float ring = smoothstep(0.012, 0.0, abs(r - 0.3 * bloom)) * 0.6;
	float stripe = step(0.47, abs(fract(u / 0.26) - 0.5));
	vec3 c = mix(base, stripe_c, stripe * 0.8);
	c = mix(c, motif_c, clamp(motif + ring, 0.0, 1.0) * 0.7);
	if (fold > 0.001) {
		vec2 lp = psy_rot(TIME * 0.013) * vec2(u, v) * 3.1;
		float lattice = psy_form_lattice(lp, 0.06) * psy_form_lattice(lp * 1.07 + vec2(0.3, TIME * 0.02), 0.08);
		c = mix(c, motif_c * 1.35, lattice * fold * 0.35);
	}
	return c;
}

// Damask with the room's grime (as the bedroom's walls look).
vec3 victorian_wallpaper(vec3 wpos, vec3 wnorm, float fold) {
	float u = abs(wnorm.x) > 0.5 ? wpos.z : wpos.x;
	float v = wpos.y;
	vec3 c = victorian_damask(u, v, VICTORIAN_PAPER_BASE, VICTORIAN_PAPER_MOTIF, VICTORIAN_PAPER_STRIPE, fold);
	float stain = psy_fbm2(vec2(u, v) * 1.3);
	c *= 0.75 + 0.35 * stain;
	return c;
}

// Plank floor along X. `flow` 0..1 makes the grain run like liquid.
// Returns the colour; `gap` (0 = seam, 1 = plank) and `streak` for roughness.
vec3 victorian_floorboards(vec3 wpos, vec3 dark, vec3 light, float plank_width, float flow,
		out float gap, out float streak) {
	float row = floor(wpos.z / plank_width);
	float plank_len = 1.4 + psy_hash12(vec2(row, 3.1)) * 1.2;
	float xo = wpos.x + psy_hash12(vec2(row, 7.7)) * plank_len;
	float col = floor(xo / plank_len);
	float id = psy_hash12(vec2(row, col));
	float fz = fract(wpos.z / plank_width);
	float fx = fract(xo / plank_len);
	gap = smoothstep(0.0, 0.035, fz) * smoothstep(1.0, 0.965, fz) * smoothstep(0.0, 0.004, fx) * smoothstep(1.0, 0.996, fx);
	float gx = xo * 1.5 + flow * TIME * (0.12 + 0.1 * psy_hash12(vec2(row, 1.3))) * (mod(row, 2.0) * 2.0 - 1.0);
	float grain = psy_fbm3(vec3(gx, wpos.z * 40.0, id * 10.0));
	streak = sin(wpos.z * 200.0 + grain * 10.0) * 0.5 + 0.5;
	return mix(dark, light, clamp(grain * 0.7 + streak * 0.15 + id * 0.35, 0.0, 1.0));
}

// Mahogany grain for the wainscot band painted onto merged memory walls.
vec3 victorian_mahogany(vec3 wpos, vec3 wnorm) {
	float u = abs(wnorm.x) > 0.5 ? wpos.z : wpos.x;
	float warp = psy_fbm3(vec3(u * 0.8, wpos.y * 6.0, 1.3));
	float rings = sin((wpos.y * 0.7 + u * 0.05) * 70.0 + warp * 14.0) * 0.5 + 0.5;
	return mix(VICTORIAN_MAHOGANY_DARK, VICTORIAN_MAHOGANY_LIGHT, clamp(warp * 0.6 + rings * 0.3, 0.0, 1.0));
}
