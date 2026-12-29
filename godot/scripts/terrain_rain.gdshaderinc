// What the weather does to a surface. The game sets these for everything at once (`terrain_demo.gd` `_weather`).
// Whatever includes this has a `hash(vec2)` and a `noise(vec2)` of its own.

global uniform float weather_wet;   // how wet the ground has got, 0 dry to 1 soaked: it lags the rain and dries after
global uniform float weather_rain;  // how hard it rains this moment, 0 to 1
global uniform vec4 weather_glow;   // weather not of this world: the light it puts in things, and which it is (0 fallout, 1 ethereal)

// That light on ground open to the sky: fallout's dust lying in specks and drifts, or the ethereal's veins
// wandering over it.
vec3 strange_glow(vec3 p, float open) {
	if (weather_glow.r + weather_glow.g + weather_glow.b < 0.002) {
		return vec3(0.0);
	}
	float much;
	if (weather_glow.a < 0.5) {
		much = smoothstep(0.72, 0.92, noise(p.xz * 37.0 + p.y * 13.0)) * 2.2 * smoothstep(0.3, 0.7, noise(p.xz * 0.6 + 3.0)) + 0.05;
	} else {
		float wander = noise(p.xz * 0.22 + TIME * 0.03) * 6.0 + noise(p.xz * 0.9) * 1.5;
		much = pow(0.5 + 0.5 * sin(wander * 3.0 + TIME * 0.6), 34.0) * (0.4 + noise(p.xz * 0.11 + 9.0)) + 0.03;
	}
	return weather_glow.rgb * much * open;
}

// The lean of standing water where drops strike it: rings that spread and die, more of them the harder it rains.
vec2 rain_rings(vec2 p) {
	vec2 sum = vec2(0.0);
	for (int k = 0; k < 2; k++) {
		vec2 q = p * (k == 0 ? 2.3 : 3.4) + float(k) * 17.3;
		vec2 cell = floor(q);
		vec2 f = fract(q);
		float h = hash(cell + float(k) * 5.1);
		if (h > weather_rain * 1.15) {
			continue;
		}
		vec2 middle = vec2(hash(cell + 1.7), hash(cell + 9.2)) * 0.5 + 0.25;
		float t = fract(TIME * (0.9 + h * 0.7) + h * 7.0);
		vec2 d = f - middle;
		float r = length(d);
		float edge = r - t * 0.42;
		sum += d / max(r, 0.001) * sin(edge * 46.0) * smoothstep(0.07, 0.0, abs(edge)) * (1.0 - t) * (1.0 - t);
	}
	return sum;
}
