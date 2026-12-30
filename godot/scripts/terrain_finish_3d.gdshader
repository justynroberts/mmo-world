shader_type spatial;
render_mode unshaded, blend_mul, depth_test_disabled, depth_draw_never, fog_disabled, cull_disabled, shadows_disabled;
// The same finish as terrain_finish.gdshader (darker corners, fine grain), as a sheet over the 3D view and not
// over the screen: it is then drawn at the size the view is drawn at, a third of a whole Retina screen's dots,
// where the sheet over the screen cost 0.85 ms of every frame. Used under the Mobile renderer.

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

void fragment() {
	vec2 off = (SCREEN_UV - 0.5) * vec2(1.0, 0.85);
	float dim = 1.0 - smoothstep(0.32, 0.78, length(off)) * 0.30;
	float grain = fract(sin(dot(floor(FRAGCOORD.xy) + fract(TIME) * 61.0, vec2(12.9898, 78.233))) * 43758.5453);
	// Twice over: the Mobile renderer keeps its picture at half brightness (so that 2 is its brightest), and
	// halves what is written here with it; a sheet of plain 1 would darken the whole view by half.
	ALBEDO = vec3(2.0 * dim * (1.0 - grain * 0.03));
}
