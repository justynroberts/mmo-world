shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
// What comes down in fallout and goes up in the ethereal: small lights on the air, each with its own flicker.

uniform vec3 tint = vec3(0.7, 1.0, 0.3);
uniform float strength = 1.0;

varying float glow;

void vertex() {
	vec3 at = MODEL_MATRIX[3].xyz;
	float size = length(MODEL_MATRIX[0].xyz);
	float away = distance(at, CAMERA_POSITION_WORLD);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0] * size, INV_VIEW_MATRIX[1] * size, INV_VIEW_MATRIX[2] * size, MODEL_MATRIX[3]);
	float own = fract(at.x * 0.37 + at.z * 0.61 + float(INSTANCE_ID) * 0.113);
	glow = smoothstep(0.5, 2.0, away) * (1.0 - smoothstep(13.0, 19.0, away)) * COLOR.a * (0.55 + 0.45 * sin(TIME * (1.5 + own * 3.0) + own * 40.0));
}

void fragment() {
	float r = length(UV - 0.5) * 2.0;
	ALBEDO = tint * strength * glow * (exp(-r * r * 5.0) - 0.006) * step(r, 1.0);
}
