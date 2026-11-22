// Memory instability, screen space: the image ghosts, tears into slices and
// bleeds colour as the memory comes apart. `level` 0..1 is set by
// PostFxEffect; `tint` is the memory's mood/atmosphere grade (always applied).
// Milestone 4:
//   `blur`   the edges of the memory are forgotten first (peripheral blur)
//   `merge`  the grade drifts toward the Victorian room's lamp-lit warmth
// Tearing re-randomises at most 3 times a second with psy_flash_safe.
shader_type canvas_item;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float level : hint_range(0.0, 1.0) = 0.0;
uniform vec3 tint : source_color = vec3(1.0);
uniform float blur : hint_range(0.0, 1.0) = 0.0;
uniform float merge : hint_range(0.0, 1.0) = 0.0;

const vec3 ROOM_GRADE = vec3(1.06, 0.95, 0.84);

void fragment() {
	vec2 uv = SCREEN_UV;
	float l = level;
	float l2 = l * l;
	// As the bedroom takes over, the image steadies: the room is real.
	float ds = psy_distortion_scale * (1.0 - merge * 0.65);

	// Slice tearing: horizontal bands slide sideways, more often as l rises.
	float band = floor(uv.y * 38.0);
	float rate = 2.0 + 10.0 * l;
	if (psy_flash_safe > 0.5) {
		rate = min(rate, 3.0);
	}
	float tick = floor(TIME * rate);
	float r = psy_hash12(vec2(band, tick));
	float tear = step(1.0 - 0.35 * l2 * (1.0 - merge * 0.5), r) * (psy_hash12(vec2(tick, band * 1.7)) - 0.5) * 0.08 * l * ds;
	uv.x += tear;

	// Slow liquid wobble weighted toward edges so center clarity holds.
	vec2 c = SCREEN_UV - 0.5;
	float periphery = smoothstep(0.18, 0.72, length(c));
	uv += vec2(sin(uv.y * 11.0 + TIME * 0.9), cos(uv.x * 9.0 - TIME * 0.7)) * 0.0028 * l * psy_motion_scale * mix(0.25, 1.0, periphery);

	// Peripheral forgetting: soft blur strictly along the outer edges of the view.
	float lod = blur * 0.85 * smoothstep(0.36, 0.78, length(c));

	// Chromatic bleed confined to outer edges and slice tears.
	float ca = (0.003 * l * periphery + abs(tear) * 0.35) * ds;
	vec3 col;
	col.r = textureLod(screen_tex, clamp(uv + vec2(ca, 0.0), vec2(0.001), vec2(0.999)), lod).r;
	col.g = textureLod(screen_tex, clamp(uv, vec2(0.001), vec2(0.999)), lod).g;
	col.b = textureLod(screen_tex, clamp(uv - vec2(ca, 0.0), vec2(0.001), vec2(0.999)), lod).b;

	// Subtle peripheral ghost rather than full-frame double vision.
	vec2 g_off = vec2(cos(TIME * 0.37), sin(TIME * 0.29)) * 0.006 * l * ds;
	vec3 ghost = textureLod(screen_tex, clamp(uv + g_off, vec2(0.001), vec2(0.999)), lod * 0.5).rgb;
	col = mix(col, max(col, ghost), 0.16 * l * ds * mix(0.25, 1.0, periphery));

	// Bleach toward a faded photograph, then grade with the memory tint,
	// which gives way to the bedroom's grade as the room takes over.
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(col, vec3(lum) * vec3(1.08, 1.0, 0.86), 0.5 * l2 * (1.0 - merge * 0.6));
	col *= mix(tint, ROOM_GRADE, merge);

	// Grain and a breathing vignette.
	float grain = psy_hash12(SCREEN_UV * 900.0 + vec2(TIME * 37.0, TIME * 11.0)) - 0.5;
	col += grain * 0.09 * l;
	float vig = smoothstep(0.85, 0.25 - 0.1 * l * sin(psy_breath_phase), length(c));
	col *= mix(1.0, vig, 0.35 + 0.4 * l);

	COLOR = vec4(col, 1.0);
}
