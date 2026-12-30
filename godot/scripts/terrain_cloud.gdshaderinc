// The shadows of clouds going over the land: wide soft patches where the sun is cut off, drifting with the wind.
// Worked out at the corners of things (a patch is a hundred metres across), so it costs a picture nothing by the dot.
global uniform float cloud_shade; // how much of the light a cloud takes: 0 under a clear or an overcast sky
#ifndef HAS_NOISE_MAP
global uniform sampler2D noise_map : repeat_enable, filter_linear;
#endif

float cloud_lit(vec2 xz) {
	vec2 p = xz / 34000.0 + TIME * vec2(0.00013, 0.00008);
	float n = textureLod(noise_map, p, 0.0).r * 0.6 + textureLod(noise_map, p * 2.9 + 0.37, 0.0).r * 0.4;
	return 1.0 - cloud_shade * smoothstep(0.44, 0.62, n);
}
