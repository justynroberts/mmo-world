shader_type spatial;
// The player's own arm, seen through their own eyes: a whole figure stands where its hand is on the pick, and
// only what hangs on the bones of that forearm and hand is drawn (`terrain_demo.gd` `_held_arm`).
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform int lo = 33; // the first and last of those bones, as the mesh numbers them
uniform int hi = 54;
varying float keep;

void vertex() {
	keep = 0.0;
	for (int k = 0; k < 4; k++) {
		int b = int(BONE_INDICES[k]);
		if (b >= lo && b <= hi) {
			keep += BONE_WEIGHTS[k];
		}
	}
}

void fragment() {
	if (keep < 0.5) {
		discard;
	}
	// (So near the eye and so large in the picture, skin as bright as it is on a figure far off glares.)
	vec3 as_made = texture(albedo_tex, UV).rgb * tint.rgb;
	ALBEDO = mix(vec3(dot(as_made, vec3(0.3, 0.6, 0.1))), as_made, 0.62) * 0.64;
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	ROUGHNESS = 0.75;
}
