shader_type spatial;
render_mode cull_disabled, specular_disabled;
// A bird seen from far below (`terrain_life.gd` moves it): two long wings, beating a while and then held out.

varying vec4 own;

void vertex() {
	own = INSTANCE_CUSTOM;
	float beat = TIME * (5.5 + own.r * 1.5) + own.g * 20.0;
	// Some of the time it glides, wings a little up.
	float beating = smoothstep(0.35, 0.5, fract(TIME * 0.07 + own.b));
	float lift = mix(0.18, sin(beat) * 0.6, beating);
	float out_by = abs(VERTEX.x);
	VERTEX.y += out_by * sin(lift) * (0.4 + 0.6 * UV.x * UV.x);
	// Swept back toward the tips.
	VERTEX.z += out_by * 0.35;
}

void fragment() {
	float out_by = abs(UV.x);
	float along = UV.y;
	// A wing broad at the body and drawn to a point, and the body between.
	float chord = mix(0.5, 0.04, pow(out_by, 0.8));
	float body = (1.0 - smoothstep(0.0, 0.09, out_by)) * 0.5;
	if (abs(along - 0.5) > max(chord, body)) {
		discard;
	}
	ALBEDO = vec3(0.035, 0.035, 0.04);
	ROUGHNESS = 0.9;
}
