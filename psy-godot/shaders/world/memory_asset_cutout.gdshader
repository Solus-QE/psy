shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/include/memory_asset_common.gdshaderinc"

void fragment() {
	float blur = clamp(psy_memory_blur * instability_amount, 0.0, 1.0);
	vec4 a = sample_asset_albedo(UV, blur);
	if (a.a < alpha_scissor_threshold) {
		discard;
	}
	vec3 col = a.rgb;
	float rough = roughness_val;
	vec3 emit = vec3(0.0);
	apply_memory_decay(col, rough, emit, UV);
	ALBEDO = col;
	ROUGHNESS = rough;
	METALLIC = metallic_val;
	EMISSION = emit;
}
