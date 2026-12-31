shader_type canvas_item;
// The country as a map sheet: the ground tinted by its height and what lies on it, lit from the north-west,
// ringed with contours every 10 up (every 50 heavier), with its sea, lakes and rivers. Drawn from two pictures
// `terrain_map.gd` keeps: `high` (the ground's height, and the depth of still water over it) and `look` (rock,
// sand, wood, and how far a river's edge is), of the whole country and, laid over that, of the ground in view.

uniform sampler2D high : filter_linear, repeat_disable;
uniform sampler2D look : filter_linear, repeat_disable;
uniform sampler2D high_near : filter_linear, repeat_disable;
uniform sampler2D look_near : filter_linear, repeat_disable;
uniform vec4 near_rect = vec4(0.0);   // x0, z0, span of the nearer pictures, and whether there are any
uniform float near_step = 4.0;        // units to a dot in them
uniform float far_step = 8.0;         // and in the whole country's
uniform vec2 centre = vec2(8192.0);   // the place in the middle of the sheet
uniform float mpp = 8.0;              // units of ground to a dot of the screen
uniform vec2 extent = vec2(1280.0, 720.0);
uniform float world = 16384.0;
uniform float sea = 48.0;
uniform float ready = 0.0;            // nothing drawn yet: a blank sheet
uniform float edge = 0.0;             // a small sheet (the corner map) is ruled round
#include "terrain_land.gdshaderinc"

float near_share(vec2 w) {
	vec2 t = (w - near_rect.xy) / max(near_rect.z, 1.0);
	vec2 inside = min(t, 1.0 - t);
	return near_rect.w * smoothstep(0.0, 0.05, min(inside.x, inside.y));
}

vec4 high_at(vec2 w, float share) {
	vec2 past = max(-w, w - world);
	if (max(past.x, past.y) > 0.0) {
		return vec4(4.0, 44.0, 0.0, 0.0); // past the country's edge it is all sea
	}
	vec4 far = texture(high, w / world);
	if (share <= 0.0) {
		return far;
	}
	return mix(far, texture(high_near, (w - near_rect.xy) / near_rect.z), share);
}

float lines(float v, float wide) {
	// A line wherever v passes a whole number, `wide` dots of the screen across.
	float f = fwidth(v);
	return 1.0 - smoothstep(wide * 0.5, wide * 0.5 + 1.0, abs(fract(v - 0.5) - 0.5) / max(f, 1e-6));
}

void fragment() {
	vec2 w = centre + (UV - 0.5) * extent * mpp;
	float share = near_share(w);
	float grain_of = mix(far_step, near_step, share);
	vec4 hd = high_at(w, share);
	vec4 lk = texture(look, w / world);
	vec2 out_of = max(-w, w - world);
	if (max(out_of.x, out_of.y) > 0.0) {
		lk = vec4(0.0, 1.0, 0.0, 1.0);
	}
	if (share > 0.0) {
		lk = mix(lk, texture(look_near, (w - near_rect.xy) / near_rect.z), share);
	}
	float h = hd.r;
	float depth = hd.g;
	// The lie of the ground, from a dot each side.
	float d = max(grain_of, mpp) * 0.75;
	vec4 east = high_at(w + vec2(d, 0.0), share);
	vec4 west = high_at(w - vec2(d, 0.0), share);
	vec4 south = high_at(w + vec2(0.0, d), share);
	vec4 north = high_at(w - vec2(0.0, d), share);
	float hx = east.r - west.r;
	float hz = south.r - north.r;
	vec2 lie = vec2(hx, hz) / (2.0 * d);
	float steep = length(lie);

	// The ground: green low, straw on the uplands, brown higher, pale on the tops.
	float up = h - sea;
	vec3 col = vec3(0.60, 0.68, 0.44);
	col = mix(col, vec3(0.74, 0.74, 0.50), smoothstep(20.0, 90.0, up));
	col = mix(col, vec3(0.76, 0.66, 0.48), smoothstep(90.0, 170.0, up));
	col = mix(col, vec3(0.70, 0.64, 0.57), smoothstep(170.0, 250.0, up));
	col = mix(col, vec3(0.93, 0.93, 0.91), smoothstep(250.0, 350.0, up));
	// Moor: heath, the colour of no other ground.
	col = mix(col, vec3(0.66, 0.55, 0.56), moor_at(w) * 0.7 * (1.0 - smoothstep(170.0, 250.0, up)));
	col = mix(col, vec3(0.40, 0.53, 0.34), lk.b * 0.8);
	col = mix(col, mix(vec3(0.66, 0.64, 0.61), col, 0.35), lk.r);
	col = mix(col, vec3(0.88, 0.82, 0.64), lk.g);
	// Lit from the north-west, the way a sheet is always shaded.
	vec3 n = normalize(vec3(-lie.x * 1.7, 1.0, -lie.y * 1.7));
	float lit = dot(n, normalize(vec3(-0.55, 0.62, -0.55)));
	col *= mix(0.58, 1.16, smoothstep(0.05, 0.95, lit));
	col *= 1.0 - 0.18 * smoothstep(0.5, 1.4, steep);
	// Contours: every 10, and every 50 heavier; the fine ones go where they would run together.
	float fine = lines(h / 10.0, 1.0) * (1.0 - smoothstep(0.18, 0.42, fwidth(h / 10.0)));
	float heavy = lines(h / 50.0, 1.6) * (1.0 - smoothstep(0.35, 0.7, fwidth(h / 50.0)));
	col = mix(col, vec3(0.42, 0.29, 0.18), max(fine * 0.30, heavy * 0.52));

	// Still water: the sea paler in the shallows, lakes a clearer blue, both with a drawn shore.
	// A shore runs through here only if there is water on one side and dry ground on the other: level ground
	// a hand over a lake is not half under it, however near nought its depth is.
	float most = max(max(east.g, west.g), max(south.g, north.g));
	float fewest = min(min(east.g, west.g), min(south.g, north.g));
	bool shore = max(most, depth) > 0.0 && min(fewest, depth) < 0.0;
	float across = max(fwidth(depth), 1e-4);
	float wet = shore ? smoothstep(-0.5, 0.5, depth / across) : step(0.0, depth);
	bool lake = h + depth > sea + 0.5;
	vec3 deep = mix(vec3(0.66, 0.82, 0.85), vec3(0.36, 0.56, 0.70), smoothstep(0.0, 26.0, depth));
	deep = mix(deep, vec3(0.29, 0.47, 0.63), smoothstep(26.0, 44.0, depth));
	if (lake) {
		deep = mix(vec3(0.52, 0.72, 0.84), vec3(0.34, 0.55, 0.74), smoothstep(0.0, 12.0, depth));
	}
	col = mix(col, deep, wet);
	float shoreline = shore ? 1.0 - smoothstep(0.6, 1.8, abs(depth) / across) : 0.0;
	col = mix(col, vec3(0.20, 0.34, 0.44), shoreline * 0.75);
	// Rivers, never thinner than can be seen.
	float far = lk.a * 255.0 / 4.0 - 16.0;
	float least = max(max(1.1 * mpp, grain_of * 0.6) - 3.0, 0.0);
	float river = (1.0 - smoothstep(least - mpp * 0.6, least + mpp * 0.6, far)) * (1.0 - wet);
	col = mix(col, vec3(0.30, 0.50, 0.70), river * 0.95);

	// A square every kilometre.
	vec2 g = w / 1000.0;
	float grid = max(lines(g.x, 1.0), lines(g.y, 1.0));
	col = mix(col, vec3(0.10, 0.12, 0.14), grid * 0.10);
	// Past the country's edge the sheet is bare sea, a little greyer.
	vec2 past = max(-w, w - world);
	col = mix(col, vec3(0.42, 0.55, 0.62), smoothstep(0.0, 60.0, max(past.x, past.y)) * 0.5);
	// The sheet itself: a little grain, darker toward its edges.
	float grain = fract(sin(dot(floor(FRAGCOORD.xy), vec2(12.9898, 78.233))) * 43758.5453);
	col *= 0.985 + grain * 0.03;
	vec2 v = UV - 0.5;
	col *= 1.0 - dot(v, v) * 0.22 * (1.0 - edge);
	col = mix(vec3(0.16, 0.19, 0.21), col, ready);
	if (edge > 0.0) {
		vec2 px = min(UV, 1.0 - UV) * extent;
		col = mix(vec3(0.05, 0.06, 0.07), col, smoothstep(0.5, 1.5, min(px.x, px.y)));
	}
	COLOR = vec4(col, 1.0);
}
