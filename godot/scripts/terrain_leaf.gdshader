shader_type spatial;
render_mode cull_disabled;
// Scanned plants: cut out by their picture, lit through by a sun behind them, and stirred by the same wind as the grass.

uniform sampler2D colour : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D bumps : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D arm : repeat_enable, filter_linear_mipmap; // occlusion, roughness
uniform vec3 tint = vec3(1.0);
uniform vec2 wind = vec2(0.8, 0.6);
uniform float sway = 0.10;
#include "terrain_cloud.gdshaderinc"
varying float under_cloud;
global uniform float weather_wind;
global uniform float weather_wet;

void vertex() {
	vec3 root = MODEL_MATRIX[3].xyz;
	under_cloud = cloud_lit(root.xz);
	float along = dot(root.xz, wind);
	float gust = 0.5 + 0.3 * sin(TIME * 0.9 - along * 0.13 + root.z * 0.05) + 0.2 * sin(TIME * 1.7 - along * 0.31 + root.x * 0.17);
	float bend = max(VERTEX.y, 0.0) * sway * (0.45 + weather_wind * 2.1) * (gust + 0.3 * sin(TIME * 3.1 + root.x * 3.0 + VERTEX.x * 5.0));
	vec3 way = inverse(mat3(MODEL_MATRIX)) * vec3(wind.x, 0.0, wind.y);
	VERTEX += way * bend;
}

void fragment() {
	vec4 c = texture(colour, UV);
	ALPHA = c.a;
	ALPHA_SCISSOR_THRESHOLD = 0.4;
	ALBEDO = c.rgb * tint * under_cloud;
	NORMAL_MAP = texture(bumps, UV).rgb;
	vec3 o = texture(arm, UV).rgb;
	AO = max(o.r, 0.55); // some sets have none, and leave it black
	ROUGHNESS = mix(max(o.g, 0.6), 0.32, weather_wet);
	SPECULAR = mix(0.25, 0.4, weather_wet);
	BACKLIGHT = c.rgb * tint * vec3(1.0, 1.0, 0.5) * 0.8;
}
