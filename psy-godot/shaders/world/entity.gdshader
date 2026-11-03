// The entity: a light-swallowing silhouette whose surface crawls more as it
// gets closer and during the ending.
shader_type spatial;
render_mode unshaded;
#include "res://shaders/include/psy_common.gdshaderinc"

uniform float jitter = 0.02;

void vertex() {
	float n = psy_noise3(VERTEX * 9.0 + vec3(TIME * 6.0));
	VERTEX += NORMAL * (n - 0.5) * jitter * (0.4 + psy_entity * 1.5 + psy_ending * 3.0);
}

void fragment() {
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	ALBEDO = vec3(0.004) + vec3(0.06, 0.01, 0.01) * rim * psy_ending;
}
