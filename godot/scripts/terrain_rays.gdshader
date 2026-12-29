shader_type spatial;
render_mode unshaded, blend_add, depth_test_disabled, depth_draw_never, fog_disabled, cull_disabled, shadows_disabled;
// Rays streaming past whatever stands before the sun: from each point of the screen, how much open sky there is
// on the way to the sun. A sheet over the whole view, drawn last.

uniform sampler2D depth_texture : hint_depth_texture, filter_nearest;
uniform vec3 toward = vec3(0.0, 0.2, 1.0);
uniform vec3 tint = vec3(1.0, 0.62, 0.30);
uniform float strength = 0.3;

varying flat vec3 sun_at; // on the screen, and how squarely it is faced

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
	vec4 clip = PROJECTION_MATRIX * vec4((VIEW_MATRIX * vec4(normalize(toward), 0.0)).xyz, 0.0);
	sun_at = vec3(clip.xy / max(clip.w, 0.001) * 0.5 + 0.5, smoothstep(0.35, 0.8, clip.w));
}

void fragment() {
	vec2 way = sun_at.xy - SCREEN_UV;
	float wide = VIEWPORT_SIZE.x / VIEWPORT_SIZE.y;
	float far = length(way * vec2(wide, 1.0));
	float open = 0.0;
	// Only what stands near the sun on the screen counts for anything (each look is weighed by how near it
	// is), so the looks are spent on that last stretch of the way and not on the whole of it: nine do what
	// sixteen did, and over the whole screen that is a third of the mist's cost at full size.
	const int LOOKS = 9;
	const float NEAR_SUN = 0.72;
	float from = max(0.0, 1.0 - NEAR_SUN / max(far * 0.92, 0.001));
	float share = 1.0 - from;
	// Each point starts a little differently, or the steps show as rings.
	float start = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
	for (int i = 0; i < LOOKS; i++) {
		float t = from + share * (float(i) + start) / float(LOOKS);
		vec2 uv = clamp(SCREEN_UV + way * t * 0.92, vec2(0.002), vec2(0.998));
		vec2 left = (sun_at.xy - uv) * vec2(wide, 1.0);
		open += step(textureLod(depth_texture, uv, 0.0).r, 0.000001) * exp(-dot(left, left) * 9.0);
	}
	open *= share / float(LOOKS);
	// On the open sky it is glow already: the rays are for what lies in front.
	float ground = step(0.000001, textureLod(depth_texture, SCREEN_UV, 0.0).r);
	ALBEDO = tint * open * strength * sun_at.z * exp(-far * 1.1) * mix(0.35, 1.0, ground);
}
