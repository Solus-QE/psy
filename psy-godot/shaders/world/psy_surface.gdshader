// Generic breathing surface: flat colour + grime noise.
// Used for plaster, stone, fabric, metal and most props.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform vec3 albedo : source_color = vec3(0.5);
uniform float roughness : hint_range(0.0, 1.0) = 0.8;
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float specular_amount : hint_range(0.0, 1.0) = 0.5;
uniform float noise_scale = 6.0;
uniform float noise_amount : hint_range(0.0, 1.0) = 0.25;
uniform float breathe_amount = 0.025;
uniform vec3 emission_color : source_color = vec3(0.0);
uniform float emission_energy = 0.0;

varying vec3 obj_pos;

void vertex() {
	obj_pos = VERTEX;
	VERTEX = psy_breathe_model(VERTEX, MODEL_MATRIX[3].xyz, breathe_amount);
}

void fragment() {
	float n = psy_fbm3(obj_pos * noise_scale);
	ALBEDO = albedo * (1.0 - noise_amount * n);
	ROUGHNESS = clamp(roughness + (n - 0.5) * 0.15, 0.0, 1.0);
	METALLIC = metallic;
	SPECULAR = specular_amount;
	EMISSION = emission_color * emission_energy;
}
