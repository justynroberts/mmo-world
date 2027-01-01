shader_type spatial;
render_mode cull_disabled;
// A dragonfly (`terrain_life.gd` moves it): a thin bright body and two pairs of narrow glassy wings, a blur.

varying vec4 own;

void vertex() {
	own = INSTANCE_CUSTOM;
	// The wings whirr: too quick to see beat, so they only shiver.
	VERTEX.y += abs(VERTEX.x) * 0.25 * sin(TIME * 70.0 + own.g * 30.0);
}

void fragment() {
	float out_by = abs(UV.x);
	float along = UV.y;
	// The body: a line down the middle, thicker at the head end. The wings: two narrow blades each side, ahead.
	float body = step(out_by, mix(0.035, 0.07, smoothstep(0.7, 0.95, along)));
	float fore = step(abs(along - 0.80), 0.06 * (1.0 - out_by * 0.5)) * step(out_by, 0.98);
	float hind = step(abs(along - 0.64), 0.07 * (1.0 - out_by * 0.5)) * step(out_by, 0.9);
	float wing = max(fore, hind) * (1.0 - body);
	if (body + wing < 0.5) {
		discard;
	}
	vec3 bright = own.a < 0.5 ? vec3(0.10, 0.45, 0.85) : (own.a < 0.8 ? vec3(0.15, 0.6, 0.3) : vec3(0.8, 0.2, 0.12));
	// (Opaque: a glassy wing drawn see-through is sorted against the water under it, and lost.)
	ALBEDO = mix(bright, vec3(0.42, 0.5, 0.54), wing);
	METALLIC = 0.6 * body;
	ROUGHNESS = mix(0.25, 0.1, wing);
}
