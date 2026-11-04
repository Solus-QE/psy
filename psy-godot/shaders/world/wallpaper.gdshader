// Victorian damask wallpaper in world space. Once perception shifts the motif
// crawls, then (psy_fx_pattern) folds into a slowly turning kaleidoscope with
// a drifting moiré lattice; the wall itself breathes with the room field.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/include/psy_common.gdshaderinc"
#include "res://shaders/include/psy_room.gdshaderinc"
#include "res://shaders/include/psy_victorian.gdshaderinc"

uniform vec3 color_base : source_color = vec3(0.16, 0.20, 0.15);
uniform vec3 color_motif : source_color = vec3(0.30, 0.27, 0.16);
uniform vec3 color_stripe : source_color = vec3(0.11, 0.14, 0.10);
uniform float breathe_amount = 0.012;

varying vec3 wpos;
varying vec3 wnorm;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (psy_room_active > 0.5) {
		VERTEX += psy_world_to_model_delta(MODEL_MATRIX, psy_room_warp(wp, CAMERA_POSITION_WORLD) - wp);
	} else {
		VERTEX = psy_breathe_model(VERTEX, MODEL_MATRIX[3].xyz, breathe_amount);
	}
	// Pattern coordinates stay on the undeformed wall so the paper does not swim.
	wpos = wp;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 rim;
	if (psy_materialize_mask(wpos, rim) < 0.5) {
		discard;
	}
	float u = abs(wnorm.x) > 0.5 ? wpos.z : wpos.x;
	float v = wpos.y;
	float crawl = 0.03 * psy_intensity * psy_motion_scale;
	u += sin(v * 3.0 + psy_breath_phase) * crawl;
	v += sin(u * 2.0 - psy_breath_phase * 0.7) * crawl;
	vec3 c = victorian_damask(u, v, color_base, color_motif, color_stripe, clamp(psy_fx_pattern, 0.0, 1.0));
	// grime: darker near floor and ceiling, water stains
	float stain = psy_fbm2(vec2(u, v) * 1.3);
	c *= mix(0.55, 1.0, smoothstep(0.0, 0.9, wpos.y)) * mix(1.0, 0.7, smoothstep(2.6, 3.4, wpos.y));
	c *= 0.75 + 0.35 * stain;
	ALBEDO = c;
	ROUGHNESS = 0.85;
	SPECULAR = 0.3;
	EMISSION = rim;
}
