shader_type particles;
// Leaves coming down in a wood: each begins under the crown of a tree (the canopy map says where those are), falls
// in swoops from side to side, turning over, and goes with the wind.
#include "terrain_canopy.gdshaderinc"
global uniform float weather_wind;
uniform vec2 wind = vec2(0.8, 0.6);
uniform float thick = 1.0; // how many of them fall: more in a wind

uint hash(uint x) {
	x = ((x >> uint(16)) ^ x) * uint(73244475);
	x = ((x >> uint(16)) ^ x) * uint(73244475);
	return (x >> uint(16)) ^ x;
}

float pick(inout uint seed) {
	seed = hash(seed + uint(0x9E3779B9));
	return float(seed & uint(0xFFFFFF)) / 16777216.0;
}

void start() {
	uint seed = hash(NUMBER + uint(1) + RANDOM_SEED);
	vec3 at = EMISSION_TRANSFORM[3].xyz + vec3((pick(seed) - 0.5) * 46.0, 3.5 + pick(seed) * 6.0, (pick(seed) - 0.5) * 46.0);
	float few = pick(seed);
	if (canopy(at.xz) < 0.4 || few > thick) {
		ACTIVE = false;
	}
	TRANSFORM = mat4(1.0);
	TRANSFORM[3].xyz = at;
	VELOCITY = vec3(0.0);
	// Its own beat, how far through its fall it is, its size and how far it has turned from green.
	CUSTOM = vec4(pick(seed), 0.0, pick(seed), pick(seed));
	COLOR = vec4(1.0);
}

void process() {
	CUSTOM.y += DELTA / LIFETIME;
	float t = TIME + CUSTOM.x * 40.0;
	float blow = 0.25 + weather_wind * 3.2;
	// Slowest at the end of each swoop, where it tips over and goes back the other way.
	vec3 v = vec3(sin(t * 1.9) * 0.9, -0.7 - 0.3 * cos(t * 3.8), cos(t * 1.3) * 0.7);
	v.xz += wind * blow;
	VELOCITY = v;
	float a = t * 1.7;
	float b = sin(t * 1.9) * 1.2 + CUSTOM.x * 6.0;
	mat3 about_up = mat3(vec3(cos(a), 0.0, -sin(a)), vec3(0.0, 1.0, 0.0), vec3(sin(a), 0.0, cos(a)));
	mat3 over = mat3(vec3(1.0, 0.0, 0.0), vec3(0.0, cos(b), sin(b)), vec3(0.0, -sin(b), cos(b)));
	// It comes out of the crown and settles into the ground small, not all at once.
	float size = mix(0.07, 0.12, CUSTOM.z) * smoothstep(0.0, 0.05, CUSTOM.y) * (1.0 - smoothstep(0.92, 1.0, CUSTOM.y));
	mat3 turned = about_up * over * size;
	TRANSFORM[0].xyz = turned[0];
	TRANSFORM[1].xyz = turned[1];
	TRANSFORM[2].xyz = turned[2];
}
