shader_type spatial;
render_mode cull_disabled, specular_disabled;
// One falling leaf (`terrain_leaffall.gdshader` moves it): its shape cut from a square, green, gold or brown, with
// the sun coming through it.

varying float turned;

void vertex() {
	turned = INSTANCE_CUSTOM.w;
}

void fragment() {
	float along = UV.y;
	float across = abs(UV.x - 0.5);
	// Broad below the middle and drawn to a point.
	float half = 0.40 * pow(sin(along * PI), 0.75) * (1.15 - along * 0.5);
	if (across > half) {
		discard;
	}
	vec3 colour = turned < 0.5 ? mix(vec3(0.20, 0.33, 0.07), vec3(0.50, 0.42, 0.09), turned * 2.0) : mix(vec3(0.50, 0.42, 0.09), vec3(0.27, 0.16, 0.07), turned * 2.0 - 1.0);
	// The rib down the middle, and veins off it.
	colour *= mix(0.7, 1.0, smoothstep(0.0, 0.03, across));
	colour *= 1.0 - 0.15 * step(0.8, fract(along * 7.0 + across * 5.0));
	ALBEDO = colour * 0.75;
	ROUGHNESS = 0.7;
	BACKLIGHT = colour * 0.45;
}
