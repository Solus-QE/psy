// Gentle screen-space warping: slow sine ripples plus a breathing zoom, and a
// short lurch whenever something happens (psy_event). Scaled by the player's
// motion comfort setting.
shader_type canvas_item;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float strength = 0.0028;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 c = uv - 0.5;
	float periphery = mix(0.25, 1.0, smoothstep(0.10, 0.60, length(c)));
	float a = strength * (psy_intensity + psy_ending * 3.8) * psy_motion_scale * periphery;
	vec2 off = vec2(sin(uv.y * 8.0 + TIME * 0.8 + psy_breath_phase),
			cos(uv.x * 6.0 - TIME * 0.6)) * a;
	off -= c * sin(psy_breath_phase) * a * 1.4;
	// event lurch: the image draws in and releases
	off -= c * psy_event * 0.014 * periphery;
	COLOR = texture(screen_tex, clamp(uv + off, vec2(0.001), vec2(0.999)));
}
