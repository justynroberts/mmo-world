shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
// Rain: each drop a thin streak, drawn out along its fall, pale against what is behind it and no brighter than
// the day is.

uniform float lit = 1.0;

varying float seen;

void vertex() {
	float away = distance(MODEL_MATRIX[3].xyz, CAMERA_POSITION_WORLD);
	// Too close they are sheets across the eye; far off they thin into the rain's own haze.
	seen = smoothstep(1.2, 5.0, away) * (1.0 - smoothstep(22.0, 34.0, away));
}

void fragment() {
	float across = 1.0 - abs(UV.x - 0.5) * 2.0;
	float along = smoothstep(0.0, 0.25, UV.y) * smoothstep(1.0, 0.6, UV.y);
	ALBEDO = vec3(0.55, 0.60, 0.66) * lit;
	ALPHA = across * along * seen * 0.32;
}
