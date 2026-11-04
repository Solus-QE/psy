// RGB split that breathes with the shared rhythm. Staged by psy_fx_chroma:
// first a faint radial fringe at the edges, then a rotational (tangential)
// split that slowly turns, as if the eye cannot agree on where colours are.
shader_type canvas_item;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float strength = 0.012;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 dir = uv - 0.5;
	float chroma = psy_fx_chroma * 0.9 + psy_ending * 2.5 * psy_distortion_scale + psy_event * 0.4 * psy_distortion_scale;
	float amt = strength * chroma * (0.75 + 0.25 * sin(psy_breath_phase));
	amt *= dot(dir, dir) * 4.0;
	vec2 tangent = vec2(-dir.y, dir.x);
	float turn = smoothstep(0.4, 1.0, psy_fx_chroma) * (0.5 + 0.5 * sin(TIME * 0.13));
	vec2 split = (dir + tangent * turn * 1.4) * amt;
	float r = texture(screen_tex, clamp(uv + split, vec2(0.001), vec2(0.999))).r;
	float g = texture(screen_tex, uv).g;
	float b = texture(screen_tex, clamp(uv - split, vec2(0.001), vec2(0.999))).b;
	COLOR = vec4(r, g, b, 1.0);
}
