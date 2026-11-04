// World-space plank floor (planks run along X). The grain crawls once
// perception shifts and flows like liquid at higher pattern levels.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/include/psy_common.gdshaderinc"
#include "res://shaders/include/psy_room.gdshaderinc"
#include "res://shaders/include/psy_victorian.gdshaderinc"

uniform vec3 color_dark : source_color = vec3(0.07, 0.035, 0.018);
uniform vec3 color_light : source_color = vec3(0.24, 0.12, 0.06);
uniform float plank_width = 0.16;

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (psy_room_active > 0.5) {
		VERTEX += psy_world_to_model_delta(MODEL_MATRIX, psy_room_warp(wpos, CAMERA_POSITION_WORLD) - wpos);
	}
}

void fragment() {
	vec3 rim;
	if (psy_materialize_mask(wpos, rim) < 0.5) {
		discard;
	}
	float gap;
	float streak;
	vec3 c = victorian_floorboards(wpos, color_dark, color_light, plank_width, clamp(psy_fx_pattern, 0.0, 1.0), gap, streak);
	// subtle crawl of the grain once perception shifts
	float row = floor(wpos.z / plank_width);
	float xo = wpos.x + psy_hash12(vec2(row, 7.7)) * (1.4 + psy_hash12(vec2(row, 3.1)) * 1.2);
	c *= 1.0 + 0.15 * psy_intensity * psy_motion_scale * sin(xo * 3.0 + psy_breath_phase * 2.0);
	ALBEDO = c * mix(0.25, 1.0, gap);
	ROUGHNESS = mix(0.9, 0.42 + streak * 0.1, gap);
	SPECULAR = 0.4;
	EMISSION = rim;
}
