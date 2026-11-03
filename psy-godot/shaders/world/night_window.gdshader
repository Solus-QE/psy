// Unshaded night backdrop seen through the bedroom window.
shader_type spatial;
render_mode unshaded, cull_disabled;
#include "res://shaders/include/psy_common.gdshaderinc"

void fragment() {
	vec2 uv = UV;
	vec3 col = mix(vec3(0.05, 0.07, 0.12), vec3(0.005, 0.008, 0.02), uv.y);
	vec2 moon = vec2(0.68, 0.25);
	float d = length((uv - moon) * vec2(1.0, 1.0));
	col += vec3(0.75, 0.8, 0.95) * smoothstep(0.075, 0.068, d) * 1.6;
	col += vec3(0.2, 0.25, 0.4) * smoothstep(0.35, 0.0, d) * 0.5;
	float stars = step(0.997, psy_hash12(floor(uv * 300.0)));
	col += vec3(stars) * 0.6 * (0.5 + 0.5 * sin(TIME * 3.0 + uv.x * 50.0));
	// rooftops silhouette
	float roof = step(uv.y, 0.98 - 0.12 * step(0.5, fract(uv.x * 3.0)) - 0.06 * step(0.7, fract(uv.x * 7.0)));
	col = mix(col, vec3(0.004), 1.0 - roof);
	col *= 1.0 + psy_intensity * 0.3 * sin(psy_breath_phase + uv.y * 4.0);
	ALBEDO = col;
}
