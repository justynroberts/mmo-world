// What the sky looks like in a direction, for the sky itself and for the water that mirrors it.

uniform float height = 0.2;  // the sun's height: 1 overhead, 0 on the horizon, below it at night
uniform float light = 1.0;   // how much of the day's light there is
uniform vec3 toward = vec3(0.0, 0.2, 1.0); // where the sun is
uniform float cloud = 0.5;   // how much of the sky has cloud on it
uniform float overcast = 0.0; // how much of it is a deck of low cloud with no blue left
uniform float gloom = 0.0;   // how dark that deck is: rain cloud
uniform vec3 moon = vec3(0.0, -1.0, 0.0); // where the moon is
uniform float moon_phase = 0.5; // 0 new, 0.5 full
uniform float fallout = 0.0; // weather not of this world: a sick green sky
uniform float ether = 0.0;   // and lights in it

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

float layers(vec2 p) {
	float sum = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 5; i++) {
		sum += noise(p) * amp;
		p = mat2(vec2(1.6, 1.2), vec2(-1.2, 1.6)) * p + 7.3;
		amp *= 0.5;
	}
	return sum;
}

uniform float sky_soft = 0.0;    // how blurred the photograph is read: 0 for the sky itself, more for haze that takes its colour
uniform sampler2D evening : source_color, filter_linear_mipmap, repeat_enable; // a photographed sky with the sun low in it
uniform float photo = 0.0;       // how much of the sky is the photograph
uniform vec2 photo_sun = vec2(0.5, 0.5); // where its sun is, across and down

vec3 sky_warm() {
	return mix(vec3(1.0, 0.95, 0.85), vec3(1.0, 0.56, 0.22), 1.0 - smoothstep(0.08, 0.55, height));
}

vec3 sky_toward(vec3 d) {
	vec3 s = normalize(toward);
	float up = max(d.y, 0.0);
	float gold = 1.0 - smoothstep(0.08, 0.55, height);   // how much of the evening's colour there is
	float near = dot(d, s) * 0.5 + 0.5;                  // 1 looking at the sun, 0 away from it
	vec3 top = mix(vec3(0.075, 0.19, 0.46), vec3(0.06, 0.145, 0.34), gold);
	vec3 low = mix(vec3(0.50, 0.63, 0.78), mix(vec3(0.36, 0.33, 0.40), vec3(1.45, 0.66, 0.20), pow(near, 6.0)), gold);
	vec3 mid = mix(vec3(0.20, 0.36, 0.62), mix(vec3(0.19, 0.27, 0.43), vec3(0.60, 0.45, 0.32), pow(near, 7.0)), gold);
	vec3 c = mix(low, mid, smoothstep(0.0, 0.22, up));
	c = mix(c, top, smoothstep(0.12, 0.75, up));
	// Light scattered round the sun, wide and then close.
	float at = max(dot(d, s), 0.0);
	vec3 warm = mix(vec3(1.0, 0.95, 0.85), vec3(1.0, 0.56, 0.22), gold);
	c += warm * (pow(at, 9.0) * 0.16 + pow(at, 60.0) * 0.6 + pow(at, 600.0) * 2.5) * smoothstep(-0.15, 0.05, height);
	// High cloud, drawn out along the wind, thinning to the horizon.
	if (d.y > 0.015 && cloud > 0.0) {
		vec2 p = d.xz / (d.y + 0.12);
		vec2 q = vec2(dot(p, vec2(0.8, 0.6)) * 0.55, dot(p, vec2(-0.6, 0.8)) * 1.5);
		float wide = layers(q * 0.9 + 3.0);
		float fine = layers(q * 3.1 + wide * 2.2);
		float thick = smoothstep(0.62 - cloud * 0.3, 1.02 - cloud * 0.2, wide * 0.72 + fine * 0.42);
		thick *= smoothstep(0.015, 0.16, d.y);
		vec3 lit = mix(vec3(1.0, 0.98, 0.95), mix(vec3(0.70, 0.45, 0.42), vec3(1.9, 1.0, 0.42), pow(near, 5.0)), gold);
		vec3 shade = mix(vec3(0.62, 0.68, 0.76), vec3(0.40, 0.33, 0.38), gold);
		// By night it is the moon's grey, not the last of the sunset.
		float dark = 1.0 - smoothstep(-0.14, 0.0, height);
		lit = mix(lit, vec3(0.62, 0.68, 0.84), dark);
		shade = mix(shade, vec3(0.30, 0.34, 0.46), dark);
		c = mix(c, mix(lit, shade, smoothstep(0.45, 1.0, thick) * 0.55), thick * 0.72);
	}
	// Toward evening the sky is a real one, turned to bring its sun round to ours.
	if (photo > 0.0) {
		float across = (atan(d.z, d.x) - atan(s.z, s.x)) / 6.2831853 + photo_sun.x;
		vec3 real = min(textureLod(evening, vec2(across, acos(clamp(max(d.y, 0.05), -1.0, 1.0)) / 3.1415927), sky_soft).rgb, vec3(7.0));
		real *= mix(vec3(1.0, 0.97, 0.95), vec3(1.30, 0.98, 0.72), pow(near, 4.0)) * 1.15;
		// The glow is where our sun stands, which may not be quite as low as the one in the picture.
		real += warm * (pow(at, 14.0) * 0.14 + pow(at, 90.0) * 0.5 + pow(at, 600.0) * 2.0);
		c = mix(c, real, photo);
	}
	// A deck of low cloud over all of it: grey, lumpy, paler toward the horizon and where the sun stands behind
	// it, and dark when it carries rain.
	if (overcast > 0.0) {
		vec2 p = d.xz / (abs(d.y) + 0.22);
		float lumps = layers(p * 0.55 + 11.0);
		float fine = layers(p * 1.9 + lumps * 1.7 + 4.0);
		float body = smoothstep(0.30, 0.80, lumps * 0.7 + fine * 0.4);
		vec3 deck = mix(vec3(0.13, 0.15, 0.19), vec3(0.40, 0.42, 0.45), body);
		deck = mix(deck, vec3(0.36, 0.39, 0.43), (1.0 - smoothstep(0.0, 0.3, up)) * 0.8);
		deck *= mix(1.0, 0.30, gloom * (0.55 + 0.45 * (1.0 - body)));
		deck *= 1.0 + pow(at, 5.0) * 0.55 * (1.0 - gloom) * smoothstep(-0.1, 0.1, height);
		deck = mix(deck, deck * vec3(1.18, 0.92, 0.80), gold * 0.45 * (1.0 - gloom));
		// It comes over in rags first, where the high cloud was thickest, and closes.
		float cover = smoothstep(1.0 - overcast * 1.25, 1.25 - overcast * 1.25, lumps * 0.6 + fine * 0.3 + 0.25);
		c = mix(c, deck, cover);
	}
	// Below the horizon, haze over far ground.
	vec3 sky = mix(c, low * 0.45, smoothstep(0.0, -0.12, d.y)) * light;
	// The moon's glow, as much as there is of the moon and of clear sky for it: in the light the sky gives and
	// on the water. The moon itself is drawn by the sky alone.
	float moonlit = (0.5 - 0.5 * cos(moon_phase * 6.2831853)) * smoothstep(-0.05, 0.1, moon.y) * (1.0 - overcast * 0.92);
	float at_moon = max(dot(d, normalize(moon)), 0.0);
	sky += vec3(0.50, 0.62, 0.85) * (0.010 + pow(at_moon, 12.0) * 0.03 + pow(at_moon, 220.0) * 0.25) * moonlit * (1.0 - smoothstep(-0.1, 0.1, height));
	// Fallout: everything goes the green of old brass, and the sky has a light of its own.
	sky = mix(sky, dot(sky, vec3(0.3, 0.5, 0.2)) * vec3(0.86, 1.0, 0.46) + vec3(0.020, 0.034, 0.004) * (0.3 + light), fallout * 0.8);
	// The ethereal: a wash of sea-green and violet, most overhead.
	sky += mix(vec3(0.03, 0.10, 0.09), vec3(0.06, 0.04, 0.13), smoothstep(0.1, 0.8, up)) * ether * (0.5 + 0.5 * up);
	return sky;
}
