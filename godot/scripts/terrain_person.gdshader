shader_type spatial;
// A person, from the mannequin: skin, hair, a tunic in their own colour with a belt, breeches and boots, each by
// where on the body it lies as the body was made (arms out), which `terrain_figure.gd` writes into the vertex
// colours: red its height over 1.9 m, green how far out from the middle, blue front to back.

uniform vec3 tint : source_color = vec3(0.16, 0.22, 0.18);
uniform vec3 skin : source_color = vec3(0.47, 0.37, 0.31);
uniform vec3 hair : source_color = vec3(0.09, 0.06, 0.04);
global uniform sampler2D noise_map;

varying vec3 made;

void vertex() {
	made = vec3(COLOR.g, COLOR.r * 1.9, COLOR.b - 0.5);
	// Cloth stands off the body: the tunic by two fingers, its skirt belling out below the belt to the hem,
	// breeches by one. The mannequin under it is all muscle, and painted on, the clothes were a second skin.
	float up = made.y;
	float clothed = (1.0 - step(0.69, made.x)) * smoothstep(0.36, 0.40, up) * (1.0 - smoothstep(1.46, 1.50, up));
	float skirt = (1.0 - step(0.24, made.x)) * smoothstep(0.74, 0.80, up) * (1.0 - smoothstep(0.80, 1.0, up));
	float loose = clothed * mix(0.010, 0.022, smoothstep(0.74, 0.80, up)) + skirt * 0.035;
	VERTEX += NORMAL * loose;
}

void fragment() {
	float out_ = made.x;
	float up = made.y;
	float fore = made.z;
	float n = texture(noise_map, vec2(out_ * 2.3 + fore * 1.7, up * 2.9)).r;
	float fine = texture(noise_map, vec2(out_ * 17.0 + fore * 13.0, up * 19.0)).r;
	float trunk = 1.0 - step(0.24, out_);
	// Breeches, and boots to under the knee.
	// (Their colour is a dye on wool, not paint: duller than given.)
	vec3 dyed = mix(vec3(dot(tint, vec3(0.3, 0.5, 0.2))), tint, 0.6) * 0.8;
	vec3 colour = mix(dyed, vec3(0.04, 0.034, 0.03), 0.85) * (0.8 + 0.4 * n);
	float rough = 0.9;
	float boots = 1.0 - smoothstep(0.36, 0.38, up + (n - 0.5) * 0.03);
	colour = mix(colour, vec3(0.045, 0.03, 0.022) * (0.7 + 0.6 * fine), boots);
	rough = mix(rough, 0.55, boots);
	// The tunic: over the hips, sleeves to the wrist, its cloth unevenly dyed and creased.
	float tunic = smoothstep(0.76, 0.79, up + (n - 0.5) * 0.04) * (1.0 - step(0.69, out_));
	colour = mix(colour, dyed * (0.75 + 0.5 * n) * (0.92 + 0.16 * fine), tunic);
	// A hem and a collar a shade darker, and a belt.
	colour *= 1.0 - 0.3 * tunic * trunk * (1.0 - smoothstep(0.79, 0.82, up));
	float belt = trunk * smoothstep(0.985, 0.995, up) * (1.0 - smoothstep(1.045, 1.055, up));
	colour = mix(colour, vec3(0.10, 0.055, 0.03) * (0.8 + 0.4 * fine), belt);
	rough = mix(rough, 0.5, belt);
	// Skin: hands, neck and head.
	float bare = max(step(0.69, out_), (1.0 - step(0.11, out_)) * smoothstep(1.49, 1.505, up));
	colour = mix(colour, skin * (0.9 + 0.2 * n), bare);
	rough = mix(rough, 0.6, bare);
	// Hair over the top and back of the head.
	float crown = trunk * smoothstep(1.66, 1.69, up + fore * -0.9 + (fine - 0.5) * 0.03) * step(1.5, up);
	colour = mix(colour, hair * (0.7 + 0.6 * fine), crown);
	rough = mix(rough, 0.7, crown);
	// A face: eyes under brows, and a mouth. Plain marks, but a blank head is a dummy's.
	float face = (1.0 - step(0.09, out_)) * step(0.05, fore) * step(1.58, up);
	float eye = 1.0 - smoothstep(0.6, 1.0, length(vec2((out_ - 0.033) / 0.013, (up - 1.722) / 0.007)));
	float brow = 1.0 - smoothstep(0.6, 1.0, length(vec2((out_ - 0.035) / 0.021, (up - 1.741 - out_ * 0.08) / 0.0045)));
	float mouth = (1.0 - smoothstep(0.018, 0.026, out_)) * (1.0 - smoothstep(0.0025, 0.005, abs(up - 1.648)));
	colour = mix(colour, vec3(0.025, 0.02, 0.018), face * eye * 0.9);
	colour = mix(colour, hair * 0.8, face * brow * 0.8);
	colour = mix(colour, colour * vec3(0.55, 0.38, 0.36), face * mouth);
	// The cheeks and under the brow a little darker, the nose's line lighter.
	colour *= 1.0 - 0.12 * face * smoothstep(0.02, 0.07, out_) * (1.0 - smoothstep(1.66, 1.72, up));
	ALBEDO = colour;
	ROUGHNESS = rough;
	SPECULAR = 0.3;
}
