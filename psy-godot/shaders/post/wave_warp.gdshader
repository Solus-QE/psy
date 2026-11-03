// Gentle screen-space warping: slow sine ripples plus a breathing zoom.
shader_type canvas_item;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float strength = 0.006;

void fragment() {
	vec2 uv = SCREEN_UV;
	float a = strength * (psy_intensity + psy_ending * 3.0);
	vec2 off = vec2(sin(uv.y * 8.0 + TIME * 0.8 + psy_breath_phase),
			cos(uv.x * 6.0 - TIME * 0.6)) * a;
	vec2 c = uv - 0.5;
	off -= c * sin(psy_breath_phase) * a * 1.6;
	COLOR = texture(screen_tex, clamp(uv + off, vec2(0.001), vec2(0.999)));
}
