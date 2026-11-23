// The Imagined City (Milestone 8): the desk city at full size. One material for
// every building; per-building instance uniforms carry its colour, height and
// the state the attention mechanic drives:
//   growth     its height relative to the true one (the voices rework what
//              you don't watch; watching settles it back to 1)
//   dissolve   0..1, a district crumbling when it has been neglected too long
//   tint       the colour of the voice that shaped this district (alpha = amount)
// Like the miniature it breathes and leans toward you, scaled by psy_fx_city
// (with a small floor: this city is always a little alive) and the comfort
// settings (psy_motion_scale). Window light is steady: nothing here flashes.
shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

#include "res://shaders/include/psy_common.gdshaderinc"

instance uniform vec4 building_color : source_color = vec4(0.55, 0.45, 0.35, 1.0);
instance uniform float building_height = 12.0;
instance uniform float growth = 1.0;
instance uniform float dissolve = 0.0;
instance uniform float phase_offset = 0.0;
instance uniform float window_seed = 0.0;
instance uniform vec4 tint : source_color = vec4(0.0);

uniform vec2 window_cell = vec2(2.4, 2.88);
uniform vec3 window_light : source_color = vec3(1.0, 0.76, 0.44);

varying vec3 world_pos;
varying float local_y;
varying vec3 world_normal;

void vertex() {
	float h = clamp(VERTEX.y / max(building_height, 0.01), 0.0, 1.0);
	VERTEX.y *= growth;
	float alive = (0.12 + psy_fx_city) * psy_motion_scale;
	float br = sin(psy_breath_phase + phase_offset);
	VERTEX.xz *= 1.0 + 0.025 * br * alive * h;
	// Lean toward the viewer (buildings carry no rotation, only a translation).
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 to = INV_VIEW_MATRIX[3].xyz - wp;
	to.y = 0.0;
	float d = length(to);
	vec2 dir = d > 0.01 ? to.xz / d : vec2(0.0);
	float lean = smoothstep(70.0, 10.0, d) * alive * 0.05;
	VERTEX.xz += dir * lean * VERTEX.y * h;
	local_y = VERTEX.y;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

float hash3(vec3 p) {
	return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
}

void fragment() {
	if (dissolve > 0.0 && hash3(floor(world_pos * 1.7)) < dissolve) {
		discard;
	}
	vec3 base = building_color.rgb;
	// Brick courses, faintly.
	float course = smoothstep(0.92, 1.0, fract(local_y / 0.36));
	base *= 1.0 - 0.08 * course;
	// Windows on the walls, from 2 m up.
	float vertical = 1.0 - abs(world_normal.y);
	vec2 uv = vec2(abs(world_normal.x) > abs(world_normal.z) ? world_pos.z : world_pos.x, local_y);
	vec2 cell = floor(uv / window_cell);
	vec2 f = fract(uv / window_cell);
	float win = step(0.3, f.x) * step(f.x, 0.7) * step(0.32, f.y) * step(f.y, 0.78) * step(0.7, vertical) * step(2.0, local_y);
	float lit = step(0.55, hash3(vec3(cell, window_seed)));
	ALBEDO = mix(base, vec3(0.04, 0.04, 0.05), win * 0.8);
	ROUGHNESS = mix(0.88, 0.25, win);
	EMISSION = win * lit * window_light * (0.9 + 1.4 * psy_fx_city) + tint.rgb * tint.a * 0.18;
}
