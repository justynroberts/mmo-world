shader_type spatial;
// The player's own arm, seen through their own eyes: a whole figure stands where its hand is on the pick, and
// only what hangs on the bones of that forearm and hand is drawn (`terrain_demo.gd` `_held_arm`).
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float dyed = 0.0;  // 1 on cloth that takes its colour from a dye: only the light and dark of its picture
uniform int worn = 0;      // on skin: the garments over it, under which it is not drawn (`person_skin.gdshader`)
uniform float glove = 0.0; // 1 on bare skin: the hand that works a pick wears a hide glove
uniform int lo = 33; // the first and last of those bones, as the mesh numbers them
uniform int hi = 54;
uniform int arm = -1; // the forearm's own bone: the glove stops where that takes over from the hand
varying float keep;
varying float sleeve;
varying float under;

void vertex() {
	under = (int(UV2.x + 0.5) & worn) != 0 ? 1.0 : 0.0;
	keep = 0.0;
	sleeve = 0.0;
	for (int k = 0; k < 4; k++) {
		int b = int(BONE_INDICES[k]);
		if (b >= lo && b <= hi) {
			keep += BONE_WEIGHTS[k];
		}
		if (b == arm) {
			sleeve += BONE_WEIGHTS[k];
		}
	}
}

void fragment() {
	if (keep < 0.5 || under > 0.001) {
		discard;
	}
	// (So near the eye and so large in the picture, skin as bright as it is on a figure far off glares.)
	vec3 as_made = texture(albedo_tex, UV).rgb * tint.rgb;
	if (dyed > 0.5) {
		float light = dot(texture(albedo_tex, UV).rgb, vec3(0.3, 0.6, 0.1));
		float middle = max(dot(textureLod(albedo_tex, vec2(0.5), 12.0).rgb, vec3(0.3, 0.6, 0.1)), 0.02);
		as_made = tint.rgb * clamp(light / middle, 0.2, 1.5);
	}
	ALBEDO = mix(vec3(dot(as_made, vec3(0.3, 0.6, 0.1))), as_made, 0.62) * 0.64;
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	ROUGHNESS = 0.75;
	if (glove > 0.5 && sleeve < 0.5) {
		// Worn hide: darker in the creases the skin's own picture has, scuffed paler in patches.
		float crease = dot(texture(albedo_tex, UV).rgb, vec3(0.3333));
		float scuff = texture(albedo_tex, UV * 7.0 + 0.37).g;
		ALBEDO = mix(vec3(0.050, 0.032, 0.020), vec3(0.150, 0.098, 0.058), smoothstep(0.25, 0.85, crease)) * mix(0.8, 1.25, smoothstep(0.35, 0.7, scuff));
		ROUGHNESS = mix(0.62, 0.85, scuff);
		// Its cuff: a darker, turned edge at the wrist.
		ALBEDO *= mix(1.0, 0.6, smoothstep(0.36, 0.5, sleeve));
	}
}
