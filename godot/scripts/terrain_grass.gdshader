shader_type spatial;
render_mode cull_disabled, world_vertex_coords;
// Blades of grass, drawn in tufts over grassy ground.
// UV: x is the side of the blade (-1 or 1), y runs from the root (0) to the tip (1). UV2: the way across the blade.
// COLOR: r a number of the tuft's own, g how dry it is, b how lush, a a number of the blade's own; a blade over
// 0.99 is a seed stalk, which only some tufts put up.

global uniform float snow_line; // how high the ground must be for snow to lie: it comes down in a cold snap
uniform vec3 root_colour : source_color = vec3(0.20, 0.24, 0.08);
uniform vec3 mid_colour : source_color = vec3(0.27, 0.36, 0.11);
uniform vec3 tip_colour : source_color = vec3(0.36, 0.46, 0.15);
uniform vec3 lush_colour : source_color = vec3(0.19, 0.31, 0.09);
uniform vec3 straw_colour : source_color = vec3(0.44, 0.41, 0.25);
uniform vec2 wind = vec2(0.8, 0.6);
uniform float sway = 0.16;
global uniform float weather_wind; // how hard it blows, 0 to 1: a breeze is 0.3
global uniform float weather_wet;
global uniform vec4 weather_glow; // weather not of this world: the light it puts in things
uniform float fade_from = 42.0; // blades shrink into the ground from here
uniform float fade_to = 60.0;   // to here, so the grass has no edge

global uniform sampler2D noise_map : repeat_enable, filter_linear;
// Where somebody has walked lately (`terrain_demo.gd` `_tread`): 1 trodden flat, fading as it springs back.
// `trodden_at`: the map's corner (x, z) and how far across it is; nothing outside it.
global uniform sampler2D trodden_map : repeat_disable, filter_linear;
global uniform vec3 trodden_at;

#include "terrain_canopy.gdshaderinc"
#include "terrain_land.gdshaderinc"
#define HAS_NOISE_MAP
#include "terrain_cloud.gdshaderinc"
varying float under_cloud;
varying float up;
varying float side;
varying float far;
varying vec4 kind;
varying float heath;
varying float shaded;
varying float by_rock;
varying float snowed; // how far up the snow the blade stands: only its tips show through

void vertex() {
	under_cloud = cloud_lit(MODEL_MATRIX[3].xz + VERTEX.xz);
	up = UV.y;
	side = UV.x;
	kind = COLOR;
	bool stalk = COLOR.a > 0.99;
	vec3 root = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	// A meadow is not a lawn: it stands taller here and is grazed short there, greener in the damp of one
	// stretch and gone to straw on the next rise.
	float stretch = textureLod(noise_map, root.xz * (1.0 / (256.0 * 37.0)), 0.0).r;
	float stand = textureLod(noise_map, root.xz * (1.0 / (256.0 * 9.0)) + vec2(0.37, 0.11), 0.0).r;
	float tallness = mix(0.7, 1.3, smoothstep(0.25, 0.75, stand));
	kind.g = clamp(kind.g + (stretch - 0.5) * 1.1, 0.0, 1.0);
	kind.b = clamp(kind.b + (0.5 - stretch) * 1.1, 0.0, 1.0);
	vec3 across = normalize((MODEL_MATRIX * vec4(UV2.x, 0.0, UV2.y, 0.0)).xyz);
	far = distance(root, CAMERA_POSITION_WORLD);
	snowed = smoothstep(snow_line - 12.0, snow_line + 14.0, root.y);
	float shrink = 1.0 - smoothstep(fade_from, fade_to, far + COLOR.r * 6.0);
	if (stalk && (COLOR.r < 0.72 || far > 30.0)) {
		shrink = 0.0;
	}
	// On the moor it is heath that grows: low, and not grass.
	heath = smoothstep(0.3, 0.62, moor_at(root.xz) + (stand - 0.5) * 0.5);
	if (!stalk) {
		shrink *= tallness * mix(1.0, 0.6, heath);
	}
	// Little grows in the shade of trees: under a crown most tufts are gone and the rest are short.
	shaded = canopy(root.xz);
	by_rock = smoothstep(0.0, 0.75, by_stone(root.xz));
	shrink *= 1.0 - smoothstep(0.15, 0.6, shaded - COLOR.r * 0.35) * mix(0.55, 1.0, step(0.3, COLOR.r));
	VERTEX = mix(root - vec3(0.0, 0.1, 0.0), VERTEX, shrink);
	// Walked through, it lies down: each blade over on its side, whichever way it fell, and springs back slowly.
	float trod = 0.0;
	if (trodden_at.z > 0.0) {
		vec2 on_map = (root.xz - trodden_at.xy) / trodden_at.z;
		if (on_map.x > 0.0 && on_map.y > 0.0 && on_map.x < 1.0 && on_map.y < 1.0) {
			trod = textureLod(trodden_map, on_map, 0.0).r * (stalk ? 1.0 : 0.92);
		}
	}
	if (trod > 0.0) {
		vec3 stood = VERTEX - root;
		float fell = COLOR.a * 6.2832 + COLOR.r * 3.0;
		vec3 lain = vec3(sin(fell), 0.0, cos(fell)) * length(stood) * 0.9 + vec3(stood.x * 0.3, stood.y * 0.12 + 0.02 * up, stood.z * 0.3);
		VERTEX = root + mix(stood, lain, trod);
	}
	// A blade is thinner than a pixel a few strides off: it is drawn wider the further it is, or it would sparkle.
	VERTEX += across * side * (1.0 - up * 0.8) * 0.0014 * clamp(far - 4.0, 0.0, 34.0);
	// Gusts cross the ground, a slow swell with a flutter on it, and each blade answers a little in its own time.
	float t = TIME;
	float along = dot(root.xz, wind);
	float gust = 0.5 + 0.3 * sin(t * 0.9 - along * 0.13 + root.z * 0.05) + 0.2 * sin(t * 1.7 - along * 0.31 + root.x * 0.17);
	float flutter = sin(t * (3.0 + COLOR.a * 2.5) + COLOR.a * 40.0 + root.x * 1.7) * (0.25 + gust);
	float blow = 0.45 + weather_wind * 2.1;
	// In a wind the gusts come faster over the ground, and each blade shakes in them.
	gust = mix(gust, 0.5 + 0.5 * sin(t * 2.3 - along * 0.21 + root.z * 0.11), smoothstep(0.5, 1.0, weather_wind) * 0.5);
	flutter *= 0.7 + weather_wind * 1.6;
	float bend = (gust * gust * 1.9 + 0.12) * sway * blow * up * up * (1.0 - trod * 0.85);
	VERTEX.xz += wind * bend + across.xz * flutter * 0.035 * up * up;
	VERTEX.y -= bend * bend * 0.9;
	// Close to, each blade is lit as the bent leaf it is; further off, as the meadow it is part of.
	NORMAL = normalize(mix(normalize(NORMAL), vec3(0.0, 1.0, 0.0), mix(0.55, 1.0, smoothstep(3.0, 22.0, far))));
}

void fragment() {
	bool stalk = kind.a > 0.99;
	vec3 leaf = mix(mid_colour, lush_colour, kind.b * 0.8);
	leaf *= 0.78 + 0.44 * kind.a;
	vec3 c = mix(root_colour, leaf, smoothstep(0.0, 0.45, up));
	c = mix(c, tip_colour * (0.8 + 0.3 * kind.a), smoothstep(0.55, 1.0, up) * 0.6);
	// Dry blades among the green, more of them where the ground is dry, and tips that have gone over.
	float dry = smoothstep(0.0, 0.12, kind.g * 0.42 - fract(kind.a * 7.31) * 0.95);
	c = mix(c, straw_colour * (0.65 + 0.4 * up), max(dry * 0.62, smoothstep(0.8, 1.0, up) * kind.g * 0.25));
	if (stalk) {
		c = straw_colour * mix(0.55, 0.95, up);
	}
	if (heath > 0.0) {
		// Heather: wiry brown stems, and about half the tufts in purple bloom at their tips.
		vec3 ling = mix(vec3(0.085, 0.07, 0.04), vec3(0.17, 0.115, 0.07), up) * (0.8 + 0.4 * kind.a);
		float bloom = step(0.45, fract(kind.r * 5.7)) * smoothstep(0.45, 0.9, up);
		ling = mix(ling, vec3(0.33, 0.12, 0.28) * (0.75 + 0.5 * kind.a), bloom);
		c = mix(c, ling, heath * 0.92);
	}
	// The fold down the middle of the leaf, seen close to.
	// Veins along it, and flecks where it has weathered.
	float close = 1.0 - smoothstep(1.0, 5.0, far);
	c *= 1.0 - close * 0.16 * (0.5 + 0.5 * sin(side * 13.0 + kind.a * 20.0));
	c *= 1.0 - close * 0.22 * step(0.80, fract(sin(floor(up * 38.0) * 12.9 + floor(side * 3.0) * 78.2 + kind.a * 311.0) * 43758.5));
	c *= 1.0 - (1.0 - abs(side)) * 0.18 * (1.0 - smoothstep(2.0, 7.0, far));
	// Down among the roots little light gets in.
	float open = mix(0.72, 1.0, smoothstep(0.0, 0.5, up));
	ALBEDO = c * open * mix(vec3(1.0), vec3(0.74, 0.86, 0.72), shaded);
	AO = open * mix(1.0, 0.6, shaded) * mix(1.0, 0.4, by_rock);
	ALBEDO *= mix(1.0, 0.7, by_rock);
	AO_LIGHT_AFFECT = 0.5;
	ROUGHNESS = mix(0.85, 0.5, weather_wet);
	SPECULAR = mix(0.04, 0.3, weather_wet); // dry blades under a high sun do not shine white
	ALBEDO *= (1.0 - weather_wet * 0.12) * under_cloud;
	// In the snow a blade is buried to near its tip, and frosted above.
	ALBEDO = mix(ALBEDO, vec3(0.60, 0.63, 0.69) * under_cloud, snowed * mix(0.95, 0.55, smoothstep(0.55, 0.95, up)));
	// Dew on the tips of some blades, near enough to see.
	float dew = step(0.86, fract(kind.a * 13.7 + kind.r * 5.1)) * smoothstep(0.62, 0.72, up) * (1.0 - smoothstep(0.80, 0.92, up)) * (1.0 - smoothstep(7.0, 14.0, far));
	ROUGHNESS = mix(ROUGHNESS, 0.22, dew);
	SPECULAR = mix(SPECULAR, 0.6, dew);
	BACKLIGHT = c * vec3(0.95, 1.0, 0.42) * up;
	// In strange weather the tips of the blades are alight, the ethereal's far more than fallout's dust on them.
	EMISSION = weather_glow.rgb * up * up * up * (weather_glow.a < 0.5 ? 0.22 : 0.85) * (0.4 + 0.6 * kind.a);
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
}
