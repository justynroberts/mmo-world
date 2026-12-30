shader_type sky;
// The air and its cloud are soft things and are worked out at half the size each way (a quarter of the dots:
// a millisecond of a frame that is all sky); the sun, stars and moon, which are sharp, at the whole of it.
render_mode use_half_res_pass;
// The sky by how high the sun is: deep blue over a pale horizon by day, and near sunset gold round the sun,
// rose opposite it, with thin high cloud lit from below; by night stars and the moon in her phase. Its light on
// the ground is worked out only when the hour or the weather changes (the Sky is told to: what moves here, the
// lights of the ethereal, is in the picture of the sky alone).

#include "res://scripts/terrain_air.gdshaderinc"

global uniform float weather_time; // seconds, for what moves in the sky: were it TIME, the sky's light would be made again every frame
global uniform float weather_flash; // lightning, 0 to 1
global uniform vec3 weather_bolt;   // and where it struck

void sky() {
	vec3 c;
	if (AT_HALF_RES_PASS || AT_CUBEMAP_PASS) {
		c = sky_toward(EYEDIR);
	} else {
		c = HALF_RES_COLOR.rgb;
	}
	// The sun itself, not in the light it throws on the ground: the sun lamp is that.
	if (!AT_CUBEMAP_PASS && !AT_HALF_RES_PASS) {
		c += sky_warm() * smoothstep(0.99990, 0.99996, dot(EYEDIR, normalize(toward))) * 40.0 * step(-0.02, height) * light * (1.0 - overcast);
		// Lightning lights the cloud from inside, most round where it struck. Not in the light the sky throws on
		// the ground, which would have to be worked out again for every flicker: the sun lamp does that.
		float night = 1.0 - smoothstep(-0.12, 0.06, height);
		float clear = 1.0 - overcast;
		// Stars: a few to a patch of sky, each its own brightness.
		if (night > 0.0 && EYEDIR.y > -0.02) {
			vec3 q = EYEDIR * 150.0;
			vec3 cell = floor(q);
			float h = hash(cell.xy + cell.z * vec2(37.0, 17.0));
			if (h > 0.988) {
				float point = smoothstep(0.30, 0.0, length(fract(q) - 0.5));
				c += vec3(0.9, 0.95, 1.0) * point * (h - 0.988) * 220.0 * night * clear * smoothstep(-0.02, 0.15, EYEDIR.y) * (0.5 + ether);
			}
		}
		// The moon: a ball lit from where the sun is to her, so she waxes and wanes.
		vec3 m = normalize(moon);
		float wide = 0.034;
		if (dot(EYEDIR, m) > cos(wide) && m.y > -0.06) {
			vec3 right = normalize(cross(vec3(0.0, 1.0, 0.0), m));
			vec3 over = cross(m, right);
			vec2 at = vec2(dot(EYEDIR, right), dot(EYEDIR, over)) / sin(wide);
			float r2 = dot(at, at);
			if (r2 < 1.0) {
				vec3 ball = vec3(at, sqrt(1.0 - r2));
				float turn = moon_phase * 6.2831853;
				float lit = smoothstep(-0.02, 0.18, dot(ball, vec3(sin(turn), 0.0, -cos(turn))));
				float seas = 0.72 + 0.28 * smoothstep(0.35, 0.65, noise(at * 2.6 + 4.0) * 0.6 + noise(at * 6.0) * 0.4);
				vec3 face = vec3(0.95, 0.93, 0.86) * seas * (lit * 1.25 + 0.015) * smoothstep(1.0, 0.9, r2);
				c = mix(c, face, clear * mix(0.35, 1.0, night) * smoothstep(-0.06, 0.02, m.y) * max(lit, 0.25 * night));
			}
		}
		// The ethereal's lights: curtains that hang and shift, green low and violet high.
		if (ether > 0.0 && EYEDIR.y > 0.03) {
			vec2 p = EYEDIR.xz / (EYEDIR.y + 0.18);
			float warp = layers(p * 0.35 + weather_time * 0.012);
			float band = sin(p.x * 1.6 + warp * 7.0 + weather_time * 0.06) * 0.5 + 0.5;
			float curtain = pow(smoothstep(0.5, 1.0, band), 2.0);
			float streak = 0.55 + 0.45 * noise(vec2(p.x * 22.0 + warp * 30.0, weather_time * 0.25));
			float fade = smoothstep(0.03, 0.25, EYEDIR.y) * (1.0 - smoothstep(0.7, 1.0, EYEDIR.y) * 0.6);
			vec3 hue = mix(vec3(0.12, 1.0, 0.45), vec3(0.55, 0.22, 1.0), smoothstep(0.2, 0.9, EYEDIR.y + warp * 0.3));
			c += hue * curtain * streak * fade * ether * mix(0.10, 0.85, night) * (1.0 - overcast * 0.8);
		}
		float near_bolt = max(dot(EYEDIR, normalize(weather_bolt)), 0.0);
		c += vec3(0.62, 0.70, 1.0) * weather_flash * (0.10 + pow(near_bolt, 3.0) * 0.9 + pow(near_bolt, 40.0) * 3.0) * (0.25 + 0.75 * overcast);
	}
	COLOR = c;
}
