shader_type canvas_item;
render_mode blend_mul, unshaded;
// Half the finish on the picture: the corners a little darker, and fine grain. It only darkens what is there, so the
// screen is never read back. The other half, cool shadows and warm lights, is `_grade` in terrain_demo.gd, done
// where the picture's tones are set.

void fragment() {
	vec2 off = (SCREEN_UV - 0.5) * vec2(1.0, 0.85);
	float dim = 1.0 - smoothstep(0.32, 0.78, length(off)) * 0.30;
	float grain = fract(sin(dot(floor(FRAGCOORD.xy / 1.5) + fract(TIME) * 61.0, vec2(12.9898, 78.233))) * 43758.5453);
	COLOR = vec4(vec3(dim * (1.0 - grain * 0.03)), 1.0);
}
