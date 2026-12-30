shader_type spatial;
render_mode cull_disabled;
// Meadow flowers, made here and not scanned (`_make_flower`): stems with a head of petals, coloured by their
// corners, nodding in the same wind as the grass. COLOR.a is 1 on petals, which the sun shines through.

uniform vec2 wind = vec2(0.8, 0.6);
uniform float sway = 0.14;
#include "terrain_cloud.gdshaderinc"
varying float under_cloud;
global uniform float weather_wind;
global uniform float weather_wet;
varying float petal;

void vertex() {
	petal = COLOR.a;
	vec3 root = MODEL_MATRIX[3].xyz;
	under_cloud = cloud_lit(root.xz);
	float along = dot(root.xz, wind);
	float gust = 0.5 + 0.3 * sin(TIME * 0.9 - along * 0.13 + root.z * 0.05) + 0.2 * sin(TIME * 1.7 - along * 0.31 + root.x * 0.17);
	float h = max(VERTEX.y, 0.0);
	float bend = h * h * sway * (0.45 + weather_wind * 2.1) * (gust + 0.3 * sin(TIME * 3.1 + root.x * 3.0 + VERTEX.x * 9.0));
	vec3 way = inverse(mat3(MODEL_MATRIX)) * vec3(wind.x, 0.0, wind.y);
	VERTEX += way * bend;
}

void fragment() {
	// The corners' colours are as they look on a screen; the light wants them as they are.
	vec3 c = pow(COLOR.rgb, vec3(2.2));
	ALBEDO = c * (1.0 - weather_wet * 0.1) * under_cloud;
	ROUGHNESS = mix(0.8, 0.5, weather_wet);
	SPECULAR = 0.1;
	BACKLIGHT = c * 0.18 * petal;
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
}
