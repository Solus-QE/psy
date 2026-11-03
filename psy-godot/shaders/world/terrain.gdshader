// Prairie ground: dry grass / dark soil in world space so distant ground
// still reads as grassland beyond the streamed blades.
shader_type spatial;
render_mode diffuse_burley;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform vec3 soil : source_color = vec3(0.06, 0.055, 0.035);
uniform vec3 grass_dark : source_color = vec3(0.09, 0.1, 0.045);
uniform vec3 grass_dry : source_color = vec3(0.3, 0.27, 0.15);

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float large = psy_fbm2(wpos.xz * 0.01);
	float mid = psy_fbm2(wpos.xz * 0.12);
	float fine = psy_noise2(wpos.xz * 3.0);
	vec3 col = mix(grass_dark, grass_dry, smoothstep(0.3, 0.75, large * 0.7 + mid * 0.3));
	col = mix(col, soil, smoothstep(0.55, 0.8, mid) * 0.5);
	col *= 0.8 + 0.3 * fine;
	ALBEDO = col;
	ROUGHNESS = 0.95;
	SPECULAR = 0.15;
}
