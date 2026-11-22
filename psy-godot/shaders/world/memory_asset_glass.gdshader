shader_type spatial;
render_mode depth_draw_opaque, cull_back;

#include "res://shaders/include/memory_asset_common.gdshaderinc"

void fragment() {
	float lvl = clamp(psy_memory_instability * instability_amount, 0.0, 1.0);
	float blur = clamp(psy_memory_blur * instability_amount, 0.0, 1.0);
	vec4 a = sample_asset_albedo(UV, blur);
	ALBEDO = a.rgb;
	ROUGHNESS = min(roughness_val, 0.14);
	METALLIC = metallic_val;
	EMISSION = emission_color * emission_energy;
	ALPHA = clamp(a.a, 0.12, 0.72) * clamp(1.0 - max(0.0, (lvl - 0.4) * 1.7), 0.0, 1.0);
}
