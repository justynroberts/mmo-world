shader_type spatial;
render_mode cull_disabled;
// Blades of grass, drawn in tufts over grassy ground. UV.y runs from the root (0) to the tip (1);
// the wind leans the tips, in gusts that cross the ground the way `wind` points.

uniform vec3 root_colour : source_color = vec3(0.05, 0.10, 0.025);
uniform vec3 tip_colour : source_color = vec3(0.24, 0.36, 0.09);
uniform vec2 wind = vec2(0.8, 0.6);
uniform float sway = 0.14;

varying float up;

void vertex() {
	up = UV.y;
	vec3 at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float along = dot(at.xz, wind);
	float gust = sin(TIME * 1.6 - along * 0.33) * 0.6 + sin(TIME * 3.3 - along * 1.1 + at.z * 0.7) * 0.4;
	vec3 lean = vec3(wind.x, 0.0, wind.y) * (gust * 0.5 + 0.35) * sway * up * up;
	VERTEX += (inverse(MODEL_MATRIX) * vec4(lean, 0.0)).xyz;
	// Lit as the ground under it is, so a meadow reads as one surface and not as a thousand cards.
	NORMAL = normalize((inverse(MODEL_MATRIX) * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
}

void fragment() {
	ALBEDO = mix(root_colour, tip_colour, up) * (0.8 + 0.4 * COLOR.r);
	ROUGHNESS = 0.82;
	SPECULAR = 0.2;
	BACKLIGHT = vec3(0.10, 0.16, 0.04) * up;
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
}
