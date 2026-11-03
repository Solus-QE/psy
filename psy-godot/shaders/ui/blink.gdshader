// Eyelids closing from top and bottom. closure 0 = open, 1 = shut.
shader_type canvas_item;

uniform float closure : hint_range(0.0, 1.0) = 0.0;
uniform float feather = 0.06;

void fragment() {
	float c = clamp(closure, 0.0, 1.0);
	float x = UV.x * 2.0 - 1.0;
	float arc = 1.0 - x * x;
	float top_edge = c * 0.56 + 0.1 * c * (1.0 - c) * arc;
	float bottom_edge = 1.0 - (c * 0.56 + 0.05 * c * (1.0 - c) * arc);
	float lid_top = 1.0 - smoothstep(top_edge - feather, top_edge, UV.y);
	float lid_bottom = smoothstep(bottom_edge, bottom_edge + feather, UV.y);
	float lid = max(lid_top, lid_bottom) * step(0.0001, c);
	float dim = c * c * 0.6;
	vec3 flesh = vec3(0.05, 0.005, 0.004) * (1.0 - c);
	COLOR = vec4(flesh, clamp(max(lid, dim), 0.0, 1.0));
}
