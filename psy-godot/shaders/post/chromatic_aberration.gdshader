// Radial RGB split that breathes with the shared rhythm.
shader_type canvas_item;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float strength = 0.012;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 dir = uv - 0.5;
	float amt = strength * (psy_intensity + psy_ending * 2.5) * (0.75 + 0.25 * sin(psy_breath_phase));
	amt *= dot(dir, dir) * 4.0;
	float r = texture(screen_tex, uv + dir * amt).r;
	float g = texture(screen_tex, uv).g;
	float b = texture(screen_tex, uv - dir * amt).b;
	COLOR = vec4(r, g, b, 1.0);
}
