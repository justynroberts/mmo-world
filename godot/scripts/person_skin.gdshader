shader_type spatial;
// A person's skin. What their clothes cover is not drawn at all: each corner of the body carries, in its second
// pair of picture coordinates, a number with one bit for every garment it lies under (`models/people/README.md`),
// and `worn` has the bits of what is on.
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
uniform vec3 tint : source_color = vec3(1.0);
uniform int worn = 0;
varying float under;

void vertex() {
	under = (int(UV2.x + 0.5) & worn) != 0 ? 1.0 : 0.0;
}

void fragment() {
	if (under > 0.001) {
		discard;
	}
	vec3 as_made = texture(albedo_tex, UV).rgb;
	ALBEDO = as_made * tint;
	ROUGHNESS = 0.58;
	SPECULAR = 0.35;
}
