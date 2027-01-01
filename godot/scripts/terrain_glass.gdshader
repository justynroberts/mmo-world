shader_type canvas_item;
render_mode blend_premul_alpha;
// What gets on the glass and in it besides rain (`terrain_demo.gd` `_glass`): the sun's flare when it is looked
// toward, and flecks that settle on it out of the air: ash in fallout, flakes in snow. Nothing of the picture is
// read: it is laid over it.

uniform vec2 sun_at = vec2(0.5, 0.3);   // where the sun is on the screen
uniform float flare = 0.0;              // how strong its flare is
uniform vec3 flare_colour : source_color = vec3(1.0, 0.9, 0.75);
uniform float flecks = 0.0;             // how much has settled on the glass
uniform vec3 fleck_colour : source_color = vec3(0.1, 0.11, 0.09);
uniform float fleck_size = 1.0;
uniform float fleck_soft = 0.25;        // 0 hard-edged (ash), 1 a soft blot (a flake melting)

vec3 hash3(vec2 p) {
	vec3 q = vec3(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)), dot(p, vec2(419.2, 371.9)));
	return fract(sin(q) * 43758.5453);
}

void fragment() {
	float aspect = SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x;
	vec3 light = vec3(0.0);
	if (flare > 0.001) {
		// A glow about the sun and a streak through it; then its ghosts, strung along the line through the middle
		// of the glass, each a disc or a ring of its own colour.
		vec2 to_sun = (UV - sun_at) * vec2(aspect, 1.0);
		float d0 = length(to_sun);
		light += flare_colour * (exp(-d0 * d0 * 26.0) * 0.22 + exp(-abs(to_sun.y) * 70.0) * exp(-abs(to_sun.x) * 2.2) * 0.1);
		vec2 axis = vec2(0.5) - sun_at;
		for (int k = 0; k < 6; k++) {
			float along = float[6](0.42, 0.78, 1.2, 1.55, 1.9, 2.3)[k];
			float size = float[6](0.035, 0.018, 0.06, 0.028, 0.1, 0.045)[k];
			vec3 tint = vec3[6](vec3(0.5, 0.8, 1.0), vec3(1.0, 0.7, 0.4), vec3(0.6, 1.0, 0.7), vec3(1.0, 0.55, 0.7), vec3(0.55, 0.6, 1.0), vec3(1.0, 0.9, 0.5))[k];
			float d = length((UV - (sun_at + axis * along)) * vec2(aspect, 1.0));
			float disc = smoothstep(size, size * 0.85, d) * mix(1.0, smoothstep(size * 0.3, size, d), k % 2 == 0 ? 0.8 : 0.3);
			light += tint * disc * (k == 4 ? 0.035 : 0.06);
		}
		light *= flare;
	}
	float cover = 0.0;
	if (flecks > 0.001) {
		for (int layer = 0; layer < 2; layer++) {
			float cells = layer == 0 ? 9.0 : 15.0;
			vec2 p = UV * vec2(aspect, 1.0) * cells + float(layer) * 7.3;
			vec2 cell = floor(p);
			vec3 own = hash3(cell + float(layer) * 19.0);
			float turn = TIME * (0.03 + own.x * 0.04) + own.y * 9.0;
			vec3 now = hash3(cell + floor(turn) * 5.7 + float(layer) * 19.0);
			float life = fract(turn);
			float here = step(now.z, flecks * 0.28);
			vec2 from = fract(p) - 0.5 - (now.xy - 0.5) * 0.6;
			// Not round: a fleck has corners.
			float ragged = 1.0 + (0.16 * sin(atan(from.y, from.x) * 2.0 + now.y * 20.0) + 0.1 * sin(atan(from.y, from.x) * 5.0 + now.x * 31.0)) * (1.0 - fleck_soft);
			float size = mix(0.02, 0.06, now.x * now.x) * fleck_size * ragged;
			float inside = smoothstep(size, size * mix(0.75, 0.1, fleck_soft), length(from));
			cover = max(cover, here * inside * smoothstep(0.0, 0.05, life) * (1.0 - smoothstep(0.6, 1.0, life)) * mix(0.8, 0.5, fleck_soft));
		}
	}
	COLOR = vec4(light * (1.0 - cover) + fleck_colour * cover, cover);
}
