// Memory instability, screen space: the image ghosts, tears into slices and
// bleeds colour as the memory comes apart. `level` 0..1 is set by
// PostFxEffect; `tint` is the memory's mood/atmosphere grade (always applied).
shader_type canvas_item;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float level : hint_range(0.0, 1.0) = 0.0;
uniform vec3 tint : source_color = vec3(1.0);

void fragment() {
	vec2 uv = SCREEN_UV;
	float l = level;
	float l2 = l * l;

	// Slice tearing: horizontal bands slide sideways, more often as l rises.
	float band = floor(uv.y * 38.0);
	float tick = floor(TIME * (2.0 + 10.0 * l));
	float r = psy_hash12(vec2(band, tick));
	float tear = step(1.0 - 0.35 * l2, r) * (psy_hash12(vec2(tick, band * 1.7)) - 0.5) * 0.08 * l;
	uv.x += tear;

	// Slow liquid wobble.
	uv += vec2(sin(uv.y * 11.0 + TIME * 0.9), cos(uv.x * 9.0 - TIME * 0.7)) * 0.004 * l;

	// Chromatic bleed.
	float ca = 0.006 * l + abs(tear) * 0.4;
	vec3 col;
	col.r = texture(screen_tex, clamp(uv + vec2(ca, 0.0), vec2(0.001), vec2(0.999))).r;
	col.g = texture(screen_tex, clamp(uv, vec2(0.001), vec2(0.999))).g;
	col.b = texture(screen_tex, clamp(uv - vec2(ca, 0.0), vec2(0.001), vec2(0.999))).b;

	// Ghost: a delayed double of the image orbits the real one.
	vec2 g_off = vec2(cos(TIME * 0.37), sin(TIME * 0.29)) * 0.012 * l;
	vec3 ghost = texture(screen_tex, clamp(uv + g_off, vec2(0.001), vec2(0.999))).rgb;
	col = mix(col, max(col, ghost), 0.45 * l);

	// Bleach toward a faded photograph, then grade with the memory tint.
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(col, vec3(lum) * vec3(1.08, 1.0, 0.86), 0.5 * l2);
	col *= tint;

	// Grain and a breathing vignette.
	float grain = psy_hash12(SCREEN_UV * 900.0 + vec2(TIME * 37.0, TIME * 11.0)) - 0.5;
	col += grain * 0.09 * l;
	vec2 c = SCREEN_UV - 0.5;
	float vig = smoothstep(0.85, 0.25 - 0.1 * l * sin(psy_breath_phase), length(c));
	col *= mix(1.0, vig, 0.35 + 0.4 * l);

	COLOR = vec4(col, 1.0);
}
