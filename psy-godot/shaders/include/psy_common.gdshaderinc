// Shared perception uniforms + noise helpers.
// Every world/post shader includes this so a single global value
// (written by PerceptionDirector / StormController) drives all effects.
//
//   psy_intensity    0..1  overall distortion level (subtle after the watch)
//   psy_onset        0..1  eases in after the watch is wound (city breathing)
//   psy_ending       0..1  ramps up when the entity arrives
//   psy_breath_phase radians, accumulating; shared breathing rhythm
//   psy_entity       0..1  entity proximity (0 far, 1 arrived)
//   psy_wind/psy_storm/psy_lightning  plains weather
//
// Milestone 4 (PerceptionDirector / PerceptionSettings):
//   psy_fx_<family>  0..~1.5 staged weight of one effect family, already
//                    scaled by the player's comfort settings
//   psy_event        0..~1 decaying pulse (blinks, clock hitches, phone, touch)
//   psy_focus        xyz = last object touched, w = how much it is "enlarged"
//   psy_motion_scale / psy_distortion_scale  comfort multipliers for legacy
//                    psy_intensity terms (reduced motion / distortion)
//   psy_flash_safe   1 = never change luminance faster than ~3 Hz
//   psy_room_active  1 while the Victorian room is the active world

global uniform float psy_intensity;
global uniform float psy_onset;
global uniform float psy_ending;
global uniform float psy_breath_phase;
global uniform float psy_entity;
global uniform float psy_wind;
global uniform float psy_storm;
global uniform float psy_lightning;
global uniform float psy_fx_breathe;
global uniform float psy_fx_scale;
global uniform float psy_fx_pattern;
global uniform float psy_fx_color;
global uniform float psy_fx_chroma;
global uniform float psy_fx_space;
global uniform float psy_fx_city;
global uniform float psy_event;
global uniform vec4 psy_focus;
global uniform float psy_motion_scale;
global uniform float psy_distortion_scale;
global uniform float psy_flash_safe;
global uniform float psy_room_active;

float psy_hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float psy_hash13(vec3 p3) {
	p3 = fract(p3 * 0.1031);
	p3 += dot(p3, p3.zyx + 31.32);
	return fract((p3.x + p3.y) * p3.z);
}

float psy_noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(psy_hash12(i), psy_hash12(i + vec2(1.0, 0.0)), u.x),
			mix(psy_hash12(i + vec2(0.0, 1.0)), psy_hash12(i + vec2(1.0, 1.0)), u.x), u.y);
}

float psy_noise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * (3.0 - 2.0 * f);
	float n000 = psy_hash13(i);
	float n100 = psy_hash13(i + vec3(1.0, 0.0, 0.0));
	float n010 = psy_hash13(i + vec3(0.0, 1.0, 0.0));
	float n110 = psy_hash13(i + vec3(1.0, 1.0, 0.0));
	float n001 = psy_hash13(i + vec3(0.0, 0.0, 1.0));
	float n101 = psy_hash13(i + vec3(1.0, 0.0, 1.0));
	float n011 = psy_hash13(i + vec3(0.0, 1.0, 1.0));
	float n111 = psy_hash13(i + vec3(1.0, 1.0, 1.0));
	return mix(mix(mix(n000, n100, u.x), mix(n010, n110, u.x), u.y),
			mix(mix(n001, n101, u.x), mix(n011, n111, u.x), u.y), u.z);
}

float psy_fbm2(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * psy_noise2(p);
		p = p * 2.03 + vec2(17.1, 9.2);
		a *= 0.5;
	}
	return v;
}

float psy_fbm3(vec3 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * psy_noise3(p);
		p = p * 2.03 + vec3(17.1, 9.2, 4.7);
		a *= 0.5;
	}
	return v;
}

// Breathing value (-1..1) for an object whose origin is `origin`.
float psy_breath(vec3 origin) {
	return sin(psy_breath_phase + dot(origin, vec3(0.9, 0.4, 1.3)));
}

// Uniform "inhale/exhale" scale of model-space vertices around the object origin.
vec3 psy_breathe_model(vec3 v, vec3 origin, float amount) {
	return v * (1.0 + amount * psy_intensity * psy_motion_scale * psy_breath(origin));
}

mat2 psy_rot(float a) {
	return mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a)));
}

// Hue rotation (YIQ), `a` in radians.
vec3 psy_hue_rotate(vec3 c, float a) {
	const mat3 to_yiq = mat3(vec3(0.299, 0.596, 0.211), vec3(0.587, -0.274, -0.523), vec3(0.114, -0.322, 0.312));
	const mat3 to_rgb = mat3(vec3(1.0, 1.0, 1.0), vec3(0.956, -0.272, -1.106), vec3(0.621, -0.647, 1.703));
	vec3 yiq = to_yiq * c;
	yiq.yz = psy_rot(a) * yiq.yz;
	return to_rgb * yiq;
}

// Klüver form constants as soft line masks (0..1): a hexagonal lattice and a
// logarithmic spiral. `p` in pattern space, `w` line width.
float psy_form_lattice(vec2 p, float w) {
	vec2 r = vec2(1.0, 1.7320508);
	vec2 h = r * 0.5;
	vec2 a = mod(p, r) - h;
	vec2 b = mod(p - h, r) - h;
	vec2 g = dot(a, a) < dot(b, b) ? a : b;
	vec2 q = abs(g);
	float edge = max(dot(q, normalize(vec2(1.0, 1.7320508))), q.x);
	return smoothstep(0.5 - w, 0.5, edge);
}

float psy_form_spiral(vec2 p, float arms, float t) {
	float r = max(length(p), 0.0001);
	float a = atan(p.y, p.x);
	float s = sin(arms * a + log(r) * 6.0 - t);
	return smoothstep(0.75, 1.0, s);
}
