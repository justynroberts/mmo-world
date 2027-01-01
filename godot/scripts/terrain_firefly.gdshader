shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
// A firefly (`terrain_life.gd` moves it): a point of yellow-green light that comes up, holds and goes out, each
// in its own time, with a faint halo about it.

uniform float out_now = 1.0;
varying float lit;

void vertex() {
	vec4 own = INSTANCE_CUSTOM;
	float size = length(MODEL_MATRIX[0].xyz);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0] * size, INV_VIEW_MATRIX[1] * size, INV_VIEW_MATRIX[2] * size, MODEL_MATRIX[3]);
	// Two or three seconds dark to one alight; some flash twice.
	float t = TIME * (0.28 + own.r * 0.22) + own.g * 9.0;
	float once = smoothstep(0.0, 0.08, fract(t)) * (1.0 - smoothstep(0.16, 0.36, fract(t)));
	float twice = smoothstep(0.0, 0.05, fract(t + 0.42)) * (1.0 - smoothstep(0.08, 0.2, fract(t + 0.42))) * step(0.6, own.b);
	lit = max(once, twice) * out_now;
}

void fragment() {
	float r = length(UV - 0.5) * 2.0;
	float core = exp(-r * r * 60.0);
	float halo = exp(-r * r * 5.0) * 0.16;
	ALBEDO = vec3(0.78, 1.0, 0.28) * (core * 3.0 + halo) * lit * step(r, 1.0);
}
