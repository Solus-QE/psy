// Shared vertex & fragment logic for imported 3D .glb memory props.
// Retains authored albedo textures / PBR colors while adding subtle analog grain
// and responding to psy_memory_instability, psy_memory_blur, psy_memory_deform.
#include "res://shaders/include/psy_common.gdshaderinc"

global uniform float psy_memory_instability;
global uniform float psy_memory_blur;
global uniform float psy_memory_deform;

uniform vec4 albedo_color : source_color = vec4(1.0);
uniform sampler2D albedo_tex : source_color, filter_nearest_mipmap, repeat_enable;
uniform float has_albedo_tex = 0.0;
uniform float roughness_val : hint_range(0.0, 1.0) = 0.78;
uniform float metallic_val : hint_range(0.0, 1.0) = 0.0;
uniform float grain_amount : hint_range(0.0, 0.3) = 0.07;

uniform vec3 emission_color : source_color = vec3(0.0);
uniform float emission_energy = 0.0;
uniform sampler2D emission_tex : source_color, filter_nearest_mipmap, repeat_enable;
uniform float has_emission_tex = 0.0;

uniform float instability_amount : hint_range(0.0, 1.0) = 1.0;
uniform float alpha_scissor_threshold : hint_range(0.0, 1.0) = 0.35;

varying vec3 asset_world_pos;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float dfm = clamp(psy_memory_deform * instability_amount, 0.0, 1.0);
	if (dfm > 0.001) {
		float ms = max(length(MODEL_MATRIX[0].xyz), 0.1);
		float h_weight = clamp(wp.y * 0.35, 0.0, 1.2);
		float nx = psy_noise3(wp * 0.7 + vec3(0.0, TIME * 0.14, 0.0)) - 0.5;
		float nz = psy_noise3(wp * 0.7 + vec3(5.3, TIME * 0.12, 1.7)) - 0.5;
		VERTEX += vec3(nx, 0.0, nz) * (dfm * 0.08 * h_weight / ms);
	}
	asset_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec4 sample_asset_albedo(vec2 uv, float blur) {
	vec2 buv = uv;
	if (blur > 0.01) {
		buv += (vec2(
			psy_noise2(uv * 2.5 + vec2(TIME * 0.04, 0.0)),
			psy_noise2(uv * 2.5 + vec2(3.7, TIME * 0.03))
		) - 0.5) * blur * 0.025;
	}
	vec4 tex = has_albedo_tex > 0.5 ? texture(albedo_tex, buv) : vec4(1.0);
	return tex * albedo_color;
}

void apply_memory_decay(inout vec3 col, inout float rough, inout vec3 emit, vec2 uv) {
	float lvl = clamp(psy_memory_instability * instability_amount, 0.0, 1.0);
	float blur = clamp(psy_memory_blur * instability_amount, 0.0, 1.0);
	float grain = psy_noise3(asset_world_pos * 11.0) - 0.5;
	col *= 1.0 + grain * grain_amount;
	rough = clamp(roughness_val + grain * 0.12, 0.05, 1.0);

	vec3 base_emit = emission_color * emission_energy;
	if (has_emission_tex > 0.5 && emission_energy > 0.001) {
		base_emit *= texture(emission_tex, uv).rgb;
	}
	emit = base_emit;

	if (lvl > 0.01 || blur > 0.01) {
		float luma = dot(col, vec3(0.299, 0.587, 0.114));
		vec3 faded = mix(vec3(luma), vec3(luma * 1.08, luma * 0.94, luma * 0.78), 0.55);
		col = mix(col, faded, clamp(max(lvl * 0.6, blur * 0.55), 0.0, 0.78));
	}

	if (lvl > 0.5) {
		float fbm = psy_fbm3(asset_world_pos * 2.1);
		float edge = (lvl - 0.5) * 2.05;
		if (fbm < edge) {
			discard;
		}
		float rim = 1.0 - smoothstep(edge, edge + 0.07, fbm);
		emit += vec3(0.88, 0.66, 0.36) * rim * 1.2;
	}
}
