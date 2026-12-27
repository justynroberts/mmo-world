shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
// Pollen, seed and dust on the air: nothing much until the sun is behind them, then sparks.

uniform vec3 toward = vec3(0.0, 0.2, 1.0);
uniform vec3 tint = vec3(1.0, 0.72, 0.40);
uniform float strength = 1.0;

varying float glow;

void vertex() {
	vec3 at = MODEL_MATRIX[3].xyz;
	float size = length(MODEL_MATRIX[0].xyz);
	float away = distance(at, CAMERA_POSITION_WORLD);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0] * size, INV_VIEW_MATRIX[1] * size, INV_VIEW_MATRIX[2] * size, MODEL_MATRIX[3]);
	// Light goes on through a mote far more than it comes back off it.
	float facing = max(dot(normalize(at - CAMERA_POSITION_WORLD), normalize(toward)), 0.0);
	glow = (0.10 + pow(facing, 5.0) * 1.5) * smoothstep(0.4, 1.6, away) * (1.0 - smoothstep(12.0, 18.0, away)) * COLOR.a;
}

void fragment() {
	float r = length(UV - 0.5) * 2.0;
	ALBEDO = tint * strength * glow * (exp(-r * r * 7.0) - 0.001) * step(r, 1.0);
}
