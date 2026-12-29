shader_type spatial;
render_mode cull_disabled, specular_disabled;
// A butterfly (`terrain_life.gd` moves it): two wings cut from squares, beating, white, yellow, brown or blue.

varying vec4 own;

void vertex() {
	own = INSTANCE_CUSTOM;
	// Wings up together and down again, quick, with a rest now and then as it glides.
	float beat = TIME * (15.0 + own.r * 7.0) + own.g * 40.0;
	float open = 0.15 + 1.05 * abs(sin(beat)) * step(0.12, fract(TIME * 0.31 + own.b));
	float out_by = abs(VERTEX.x);
	VERTEX.y += out_by * sin(open);
	VERTEX.x = sign(VERTEX.x) * out_by * cos(open);
	// And it bobs as they beat.
	VERTEX.y += sin(beat) * 0.012;
}

void fragment() {
	float out_by = abs(UV.x);
	float along = UV.y;
	// A fore wing and a hind wing, each rounded.
	float fore = length((vec2(out_by, along) - vec2(0.45, 0.68)) * vec2(1.0, 1.7));
	float hind = length((vec2(out_by, along) - vec2(0.36, 0.3)) * vec2(1.25, 1.9));
	if (min(fore - 0.5, hind - 0.42) > 0.0) {
		discard;
	}
	vec3 colour = own.a < 0.4 ? vec3(0.86, 0.85, 0.78) : (own.a < 0.65 ? vec3(0.85, 0.72, 0.18) : (own.a < 0.88 ? vec3(0.55, 0.30, 0.10) : vec3(0.25, 0.42, 0.75)));
	// Dark at the tips and along the edge.
	colour *= mix(1.0, 0.35, smoothstep(0.34, 0.5, max(fore, hind * 1.15)) * step(0.4, own.a));
	ALBEDO = colour * 0.42; // a white wing in the sun is bright, but not a lamp
	ROUGHNESS = 0.9;
	BACKLIGHT = colour * 0.1;
}
