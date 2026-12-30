shader_type spatial;
// A scattered stone, as its model's own material drew it (colour, bumps, roughness, the dark of its creases),
// with the clouds' shadows going over it as they go over the ground it lies on.
#include "terrain_cloud.gdshaderinc"
varying float under_cloud;

uniform vec4 tint : source_color = vec4(1.0);
uniform sampler2D colour_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_map : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rough_map : hint_default_white, filter_linear_mipmap, repeat_enable; // creases in red, roughness in green
uniform float bumps = 1.0;
uniform float rough = 1.0;
uniform float creased = 0.0;

void vertex() {
	under_cloud = cloud_lit(MODEL_MATRIX[3].xz);
}

void fragment() {
	vec3 orm = texture(rough_map, UV).rgb;
	ALBEDO = texture(colour_map, UV).rgb * tint.rgb * under_cloud;
	NORMAL_MAP = texture(normal_map, UV).rgb;
	NORMAL_MAP_DEPTH = bumps;
	ROUGHNESS = rough * orm.g;
	AO = mix(1.0, orm.r, creased);
}
