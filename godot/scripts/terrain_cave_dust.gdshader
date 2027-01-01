shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
// Dust on the still air under ground: nothing in the dark, and in a lamp's light each mote a point that turns
// and catches it. Brightest near the lamp, gone a few strides off.

uniform vec3 lamp_at = vec3(0.0);
uniform vec3 tint = vec3(1.0, 0.86, 0.68);
uniform float strength = 1.0;
uniform float reach = 8.5;

varying float glow;

void vertex() {
	vec3 at = MODEL_MATRIX[3].xyz;
	float size = length(MODEL_MATRIX[0].xyz);
	float away = distance(at, CAMERA_POSITION_WORLD);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0] * size, INV_VIEW_MATRIX[1] * size, INV_VIEW_MATRIX[2] * size, MODEL_MATRIX[3]);
	float from_lamp = distance(at, lamp_at);
	float lit = 1.0 / (1.0 + from_lamp * from_lamp * 0.18) * (1.0 - smoothstep(reach * 0.6, reach, from_lamp));
	// Each turns in its own time: a flat fleck shows its face and then its edge.
	float id = float(INSTANCE_ID);
	float turn = 0.45 + 0.55 * abs(sin(TIME * (0.6 + fract(id * 0.37) * 2.2) + id * 1.7));
	glow = lit * turn * smoothstep(0.25, 0.9, away) * COLOR.a;
}

void fragment() {
	float r = length(UV - 0.5) * 2.0;
	ALBEDO = tint * strength * glow * (exp(-r * r * 6.0) - 0.002) * step(r, 1.0);
}
