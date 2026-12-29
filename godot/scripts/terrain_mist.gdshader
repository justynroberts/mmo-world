shader_type fog;
// Mist that lies in low ground and over the water: carried along a flow map of the ground, so it slides round
// hills and down into hollows, and lies by its height above the ground under it as well as by how low that is.

uniform sampler2D flow : filter_linear, repeat_disable; // which way the air goes (red, green), and the ground's height (blue)
uniform float across = 256.0; // how much ground the map covers
uniform float level = 20.0;
uniform float depth = 4.5;    // how far up from `level` low ground reaches
uniform float skin = 2.4;     // how far up off the ground it lies
uniform float thickness = 0.05;
uniform vec3 tint : source_color = vec3(0.92, 0.92, 0.94);

float hash(vec3 p) {
	p = fract(p * 0.3183 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x), mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x), mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float bank(vec3 p, vec2 way, float phase) {
	p.xz -= way * phase * 14.0;
	return noise(vec3(p.x * 0.055, p.y * 0.16, p.z * 0.055)) * 0.68 + noise(vec3(p.x * 0.17, p.y * 0.4, p.z * 0.17) + 9.0) * 0.32;
}

void fog() {
	vec3 p = WORLD_POSITION;
	vec3 map = textureLod(flow, p.xz / across, 0.0).rgb;
	// Two copies carried along the flow, each fading out as it is stretched too far and the other fading in.
	float a = fract(TIME * 0.035);
	float b = fract(TIME * 0.035 + 0.5);
	float banks = mix(bank(p, map.rg, a), bank(p + 31.0, map.rg, b), abs(a * 2.0 - 1.0));
	float low = exp(-max(map.b - level, 0.0) / depth);
	float over = exp(-max(p.y - max(map.b, level), 0.0) / skin);
	// None under the ground: a cave's air is still and dark, and mist there would be lit by a sky it cannot see.
	float open = smoothstep(map.b - 4.0, map.b - 1.5, p.y);
	DENSITY = open * thickness * (low * over * smoothstep(0.32, 0.72, banks) * 2.4 + 0.10 * exp(-max(p.y - level, 0.0) / 14.0));
	ALBEDO = tint;
}
