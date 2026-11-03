// Persian-style rug on a PlaneMesh (UV 0..1).
shader_type spatial;
render_mode diffuse_burley;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform vec3 field_color : source_color = vec3(0.28, 0.05, 0.04);
uniform vec3 border_color : source_color = vec3(0.07, 0.06, 0.12);
uniform vec3 accent_color : source_color = vec3(0.55, 0.42, 0.2);

void fragment() {
	vec2 uv = UV;
	vec2 c = uv - 0.5;
	float edge = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
	float border = step(edge, 0.09);
	float band = smoothstep(0.004, 0.0, abs(edge - 0.1)) + smoothstep(0.004, 0.0, abs(edge - 0.07));
	float rot = psy_intensity * 0.6 * sin(psy_breath_phase * 0.5);
	c = mat2(vec2(cos(rot), -sin(rot)), vec2(sin(rot), cos(rot))) * c;
	float a = atan(c.y, c.x);
	float r = length(c * vec2(1.0, 1.4));
	float medallion = smoothstep(0.2 + 0.04 * cos(a * 8.0), 0.18 + 0.04 * cos(a * 8.0), r);
	float lattice = smoothstep(0.03, 0.0, abs(sin(uv.x * 40.0) * sin(uv.y * 30.0)));
	vec3 col = field_color * (0.8 + 0.3 * lattice);
	col = mix(col, border_color, border);
	col = mix(col, accent_color, clamp(band + medallion * 0.6, 0.0, 1.0));
	col *= 0.75 + 0.3 * psy_noise2(uv * 200.0);
	ALBEDO = col;
	ROUGHNESS = 1.0;
	SPECULAR = 0.1;
}
