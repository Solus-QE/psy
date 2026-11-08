// Title screen (MainMenu): the bedroom seen half-asleep. Soft focus that
// falls off towards the edges, a faint colour split in the blur, a slow
// dream drift, a warm desaturated grade, a darker left side for the menu
// text, vignette and film grain. Eyelids are drawn on top by blink.gdshader.
shader_type canvas_item;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
// Where the eye rests (screen UV); everything blurs away from it.
uniform vec2 focus = vec2(0.64, 0.46);
uniform float blur = 3.2;
uniform float drift = 1.0;
uniform float fringe = 1.0;
uniform float saturation = 0.78;
uniform float left_shade = 0.62;
uniform float vignette = 0.9;
uniform float grain = 0.05;
// Extra darkness (0..1): the backdrop fading in and out.
uniform float fade : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec2 uv = SCREEN_UV;
	float aspect = SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x;
	vec2 d = (uv - focus) * vec2(aspect, 1.0);
	float r = length(d);
	float m = psy_motion_scale * drift;
	uv += vec2(sin(uv.y * 3.1 + TIME * 0.31), cos(uv.x * 2.3 + TIME * 0.23)) * 0.0022 * m;
	float soft = smoothstep(0.12, 0.85, r);
	float lod = soft * blur;
	vec2 split = (uv - focus) * 0.008 * soft * fringe * psy_distortion_scale;
	vec3 col;
	col.r = textureLod(screen_tex, uv + split, lod).r;
	col.g = textureLod(screen_tex, uv, lod).g;
	col.b = textureLod(screen_tex, uv - split, lod).b;
	// A little bloom from the blurred image: warm light swims in the dark.
	vec3 halo = textureLod(screen_tex, uv, lod + 2.0).rgb;
	col += halo * halo * 0.35;
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(vec3(lum), col, saturation);
	float shade = smoothstep(0.0, 0.4, lum);
	col *= mix(vec3(0.9, 0.93, 1.06), vec3(1.07, 0.99, 0.88), shade);
	col *= mix(1.0 - left_shade, 1.0, smoothstep(0.04, 0.62, SCREEN_UV.x));
	vec2 c = (SCREEN_UV - 0.5) * vec2(aspect, 1.0);
	col *= 1.0 - smoothstep(0.32, 1.05, length(c)) * vignette;
	float n = psy_hash12(SCREEN_UV * vec2(1920.0, 1080.0) + fract(TIME * 37.0) * 100.0) - 0.5;
	col += n * grain;
	col *= 1.0 - fade;
	COLOR = vec4(max(col, vec3(0.0)), 1.0);
}
