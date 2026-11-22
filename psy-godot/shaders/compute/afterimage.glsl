#[compute]
#version 450

// Visual persistence (palinopsia) for the 3D image, before any canvas layer:
// a history buffer keeps a decaying copy of past frames; bright things leave
// trails, and a faint double of the recent past lingers over the present.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba16f, set = 0, binding = 0) uniform image2D color_image;
layout(rgba16f, set = 0, binding = 1) uniform image2D history_image;

layout(push_constant, std430) uniform Params {
	vec2 raster_size;
	float persistence; // per-frame history retention, 0..0.97
	float strength;    // 0..1, how much of the history is shown
	float reset;       // 1 = forget everything (world change, teleport)
	float pad0;
	float pad1;
	float pad2;
} params;

void main() {
	ivec2 uv = ivec2(gl_GlobalInvocationID.xy);
	if (uv.x >= int(params.raster_size.x) || uv.y >= int(params.raster_size.y)) {
		return;
	}
	vec4 cur = imageLoad(color_image, uv);
	vec3 hist = imageLoad(history_image, uv).rgb;
	if (params.reset > 0.5 || any(isnan(hist))) {
		hist = cur.rgb;
	}
	vec3 h = mix(cur.rgb, hist, params.persistence);
	imageStore(history_image, uv, vec4(h, 1.0));
	// Keep the central focal region sharp; restrict trails toward the periphery
	// and luminous highlights so moving the camera never smears everything into blur.
	vec2 ndc = (vec2(uv) + 0.5) / max(params.raster_size, vec2(1.0)) - 0.5;
	float edge = smoothstep(0.16, 0.72, length(ndc));
	float cur_lum = dot(cur.rgb, vec3(0.299, 0.587, 0.114));
	float hist_lum = dot(h, vec3(0.299, 0.587, 0.114));
	float highlight = smoothstep(0.05, 0.35, hist_lum - cur_lum) * smoothstep(0.28, 0.75, hist_lum);
	vec3 trail = max(cur.rgb, h * vec3(1.0, 0.96, 1.04));
	vec3 ghost = mix(cur.rgb, h, params.strength * (0.06 + 0.18 * edge));
	float glint_mix = params.strength * clamp(highlight * 0.65 + edge * 0.32, 0.0, 0.75);
	vec3 outc = mix(ghost, max(ghost, trail), glint_mix);
	imageStore(color_image, uv, vec4(outc, cur.a));
}
