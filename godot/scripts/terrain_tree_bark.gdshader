shader_type spatial;
// A tree's trunk and boughs: photographed bark wrapped round them, and pale cut wood where it has been felled.
#include "terrain_tree.gdshaderinc"

uniform sampler2D colour : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D bumps : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rough : repeat_enable, filter_linear_mipmap;
uniform vec3 tint = vec3(1.0);
global uniform float weather_wet;
varying float cut;

void vertex() {
	cut = COLOR.a;
	under_cloud = cloud_lit(MODEL_MATRIX[3].xz);
	VERTEX += tree_lean(MODEL_MATRIX, VERTEX);
}

void fragment() {
	vec3 bark = texture(colour, UV).rgb;
	// A photograph of bark close to is harsher than a trunk is seen across a wood.
	bark = mix(vec3(dot(bark, vec3(0.3333))) * vec3(1.1, 0.98, 0.9), bark, 0.45) * tint * COLOR.rgb;
	// Where it was cut: the rings of its years, from the heart out.
	float out_from = length(UV);
	vec3 wood = mix(vec3(0.62, 0.45, 0.25), vec3(0.78, 0.63, 0.40), 0.5 + 0.5 * sin(out_from * 46.0 + sin(UV.x * 9.0) * 1.4));
	wood *= mix(0.72, 1.0, smoothstep(0.0, 0.25, out_from)) * mix(1.0, 0.6, smoothstep(0.86, 1.0, out_from));
	ALBEDO = mix(bark, wood, cut) * mix(1.0, 0.72, weather_wet) * under_cloud;
	NORMAL_MAP = mix(texture(bumps, UV).rgb, vec3(0.5, 0.5, 1.0), cut);
	NORMAL_MAP_DEPTH = 1.5;
	ROUGHNESS = mix(mix(texture(rough, UV).r, 0.7, cut), 0.35, weather_wet * 0.6);
	SPECULAR = 0.12;
}
