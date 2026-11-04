// Victorian room perception, applied in WORLD space so that every surface in
// the room follows one continuous deformation field: walls stay watertight,
// the wainscot stays on the wall, furniture stays on the floor.
// Include after psy_common.gdshaderinc. Usage in vertex():
//
//     vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
//     vec3 moved = psy_room_warp(wp, CAMERA_POSITION_WORLD);
//     VERTEX += psy_world_to_model_delta(MODEL_MATRIX, moved - wp);
//
// and in fragment():
//
//     vec3 rim;
//     if (psy_materialize_mask(world_pos, rim) < 0.5) { discard; }
//     EMISSION += rim;
//
// Instance uniforms (set per GeometryInstance3D from GDScript):
//   psy_anchor       xyz = the prop's origin (feet) in world space, w = seed.
//                    w < 0 (default) = not a prop: no perceived-size change.
//                    ProcProp sets it on its generated meshes.
//   psy_materialize  0..1, default 1. Below 1 the surface dissolves along a
//                    noise front with a warm ember rim (room fragments forming
//                    inside a memory).

instance uniform vec4 psy_anchor = vec4(0.0, 0.0, 0.0, -1.0);
instance uniform float psy_materialize = 1.0;

const vec3 PSY_ROOM_CENTER = vec3(0.0, 1.5, 0.0);

// Perceived size (Alice in Wonderland syndrome): each prop slowly swells or
// shrinks and stretches vertically about its feet, on its own seeded rhythm.
// The last thing touched (psy_focus) looms larger for a few seconds.
vec3 psy_prop_scale(vec3 wp) {
	if (psy_anchor.w < 0.0) {
		return wp;
	}
	float s = psy_anchor.w;
	float t = TIME * 0.05 + s * 6.2831;
	float size = sin(t) * 0.6 + sin(t * 2.3 + 1.7) * 0.4;
	float stretch = sin(t * 0.71 + s * 3.1);
	float amt = psy_fx_scale;
	float uniform_k = 1.0 + size * 0.09 * amt + psy_event * 0.02 * sin(s * 40.0)
			+ psy_fx_breathe * 0.014 * sin(psy_breath_phase + s * 6.2831);
	vec3 k = vec3(uniform_k, uniform_k * (1.0 + stretch * 0.06 * amt), uniform_k);
	float f = psy_focus.w * (1.0 - smoothstep(0.4, 1.8, distance(psy_anchor.xyz, psy_focus.xyz)));
	k *= 1.0 + f * 0.12;
	return psy_anchor.xyz + (wp - psy_anchor.xyz) * k;
}

// The room as a whole: a breathing membrane (radial inhale with travelling
// noise), an inhale on every event pulse, teleopsia (what is far recedes, what
// is within reach stays true to the collision shapes) and a ceiling that rises.
vec3 psy_room_field(vec3 wp, vec3 cam) {
	vec3 rel = wp - PSY_ROOM_CENTER;
	float n = psy_noise3(wp * 0.55 + vec3(0.0, TIME * 0.07, TIME * 0.05)) - 0.5;
	float b = sin(psy_breath_phase + dot(wp, vec3(0.35, 0.2, 0.28)));
	float breathe = psy_fx_breathe * (0.009 * b + 0.018 * n) + psy_event * 0.022;
	wp += rel * breathe;
	vec3 to = wp - cam;
	float d = length(to);
	float recede = psy_fx_space * 0.11 * smoothstep(1.3, 4.5, d) * (0.7 + 0.3 * sin(TIME * 0.11));
	wp += to * recede;
	wp.y += psy_fx_space * 0.24 * smoothstep(2.4, 3.4, wp.y);
	return wp;
}

// Both, gated so the room's warp never leaks into another world.
vec3 psy_room_warp(vec3 wp, vec3 cam) {
	if (psy_room_active < 0.5) {
		return wp;
	}
	return psy_room_field(psy_prop_scale(wp), cam);
}

vec3 psy_world_to_model_delta(mat4 model, vec3 world_delta) {
	return inverse(mat3(model)) * world_delta;
}

// 1 = keep the fragment, 0 = discard it. `rim` receives the glow of the front.
float psy_materialize_mask(vec3 wp, out vec3 rim) {
	rim = vec3(0.0);
	if (psy_materialize >= 0.999) {
		return 1.0;
	}
	float n = psy_fbm3(wp * 2.6 + vec3(0.0, TIME * 0.15, 0.0));
	float edge = psy_materialize * 1.15 - 0.08;
	if (n > edge) {
		return 0.0;
	}
	float front = 1.0 - smoothstep(edge - 0.025, edge, n);
	rim = vec3(1.0, 0.5, 0.18) * (1.0 - front) * 1.3;
	return 1.0;
}
