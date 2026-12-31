shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha;
// Hair, brows, lashes and beards: cards cut out of a picture. Whatever colour the picture was made in, only its
// light and dark is kept, and the colour is the person's own.
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic;
uniform bool has_normal = false;
uniform vec3 colour : source_color = vec3(0.3, 0.22, 0.16);

void fragment() {
	vec4 as_made = texture(albedo_tex, UV);
	// Light and dark against the picture's own middle (its smallest copy): so a picture made black and one made
	// fair come out the same colour, strand for strand.
	float light = dot(as_made.rgb, vec3(0.3, 0.6, 0.1));
	float middle = max(dot(textureLod(albedo_tex, vec2(0.5), 12.0).rgb, vec3(0.3, 0.6, 0.1)), 0.015);
	ALBEDO = colour * clamp(light / middle, 0.25, 2.6);
	ALPHA = as_made.a;
	ALPHA_SCISSOR_THRESHOLD = 0.35;
	if (has_normal) {
		NORMAL_MAP = texture(normal_tex, UV).rgb;
		NORMAL_MAP_DEPTH = 1.6;
	}
	// Hair shines along its light strands and not in the dark between them: one even shine made it a moulding.
	float strand = clamp(light / middle - 0.7, 0.0, 1.0);
	ROUGHNESS = mix(0.9, 0.62, strand);
	SPECULAR = mix(0.05, 0.26, strand);
}
