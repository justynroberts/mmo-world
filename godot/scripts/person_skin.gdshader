shader_type spatial;
// A person's skin. What their clothes cover is not drawn at all: each corner of the body carries, in its second
// pair of picture coordinates, a number with one bit for every garment it lies under (`models/people/README.md`),
// and `worn` has the bits of what is on.
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
uniform vec3 tint : source_color = vec3(1.0);
uniform int worn = 0;
// Looked at closely (the first screen): the pores and creases of the picture stand in relief, by this much.
uniform float relief = 0.0;
varying float under;

void vertex() {
	under = (int(UV2.x + 0.5) & worn) != 0 ? 1.0 : 0.0;
}

void fragment() {
	if (under > 0.001) {
		discard;
	}
	vec3 as_made = texture(albedo_tex, UV).rgb;
	float light = dot(as_made, vec3(0.3, 0.6, 0.1));
	// A tint that lightens the picture would make it orange, as more of every colour does to brown: so the
	// lighter it is made, the less of its colour it keeps.
	float lighter = max(max(tint.r, tint.g), max(tint.b, 1.0));
	ALBEDO = mix(vec3(light), as_made, 1.0 / pow(lighter, 1.5)) * tint;
	if (relief > 0.0) {
		// The picture's own light and dark taken as height: darker is deeper.
		vec3 across = dFdx(VERTEX);
		vec3 down = dFdy(VERTEX);
		vec3 r1 = cross(down, NORMAL);
		vec3 r2 = cross(NORMAL, across);
		float det = dot(across, r1);
		vec3 slope = sign(det) * (dFdx(light) * r1 + dFdy(light) * r2);
		NORMAL = normalize(abs(det) * NORMAL - relief * slope);
	}
	// Redder and darker is lips and the rims of the eyes, which are wetter than the rest.
	float wet = clamp((as_made.r - as_made.g * 1.55) * 6.0, 0.0, 1.0);
	ROUGHNESS = mix(0.56, 0.34, wet);
	SPECULAR = 0.38;
}
