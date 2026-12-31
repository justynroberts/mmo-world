shader_type spatial;
render_mode cull_disabled;
// Cloth that takes a dye: the light and dark of its own picture, in the colour it was dyed.
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic;
uniform bool has_normal = false;
uniform vec3 dye : source_color = vec3(0.8, 0.76, 0.66);

uniform float grow = 0.0; // let out or taken in by this much, so one garment lies clear of another

void vertex() {
	VERTEX += NORMAL * grow;
}

void fragment() {
	vec4 as_made = texture(albedo_tex, UV);
	float light = dot(as_made.rgb, vec3(0.3, 0.6, 0.1));
	float middle = max(dot(textureLod(albedo_tex, vec2(0.5), 12.0).rgb, vec3(0.3, 0.6, 0.1)), 0.02);
	ALBEDO = dye * clamp(light / middle, 0.2, 1.25) * 0.88;
	if (has_normal) {
		NORMAL_MAP = texture(normal_tex, UV).rgb;
	}
	ROUGHNESS = 0.85;
	SPECULAR = 0.2;
}
