shader_type spatial;
// The ground, from photographed texture sets: colour, surface normal, and one picture holding
// occlusion (red), roughness (green) and height (blue) for each of grass, soil, rock and sand.
// Laid on from three sides so cliffs and cave walls do not stretch. Where two materials meet, the
// higher one wins, so grass breaks up into soil rather than fading across it.
// Laid over those: stony earth where grass gives way, moss on the tops of rocks, bare patches in turf, and
// damp by the water. Each picture is seen again far larger from a distance, so it does not show as tiles.
// COLOR carries how much of grass, soil, rock and sand a vertex is (r, g, b, a); UV.x how roofed over it is
// (0 under open sky, 1 in a cave), where nothing grows, the floor is earth and fallen stone, water comes down
// the walls and little of the sky's light arrives.
// terrain_demo.gdshader is the fallback when the pictures are not in the project.

global uniform float snow_line; // how high the ground must be for snow to lie: it comes down in a cold snap
uniform sampler2D grass_colour : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D grass_normal : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D grass_orh : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D soil_colour : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D soil_normal : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D soil_orh : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_colour : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_normal : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_orh : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D sand_colour : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D sand_normal : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D sand_orh : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D stones_colour : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D stones_normal : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D stones_orh : repeat_enable, filter_linear_mipmap_anisotropic;
// What is built: cut stone laid in courses, and sawn boards.
uniform sampler2D litter_colour : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D litter_normal : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D litter_orh : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 litter_tint = vec3(0.42, 0.355, 0.275);
uniform float wood_dark = 0.6; // how much of the sky's light is left under the crowns of trees
uniform sampler2D brick_colour : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D brick_normal : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D brick_orh : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D timber_colour : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D timber_normal : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D timber_orh : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 brick_tint = vec3(1.02, 1.03, 1.06);
uniform vec3 timber_tint = vec3(1.1, 1.02, 0.94);

// How many units of ground one copy of each picture covers: grass, soil, rock, sand; and stones.
uniform vec4 spans = vec4(3.2, 3.0, 4.6, 5.0);
uniform float stones_span = 2.6;
// Photographed colour is often darker than the ground it came from; these bring each back to a
// believable brightness and can tint it. Above 1 brightens.
uniform vec3 grass_tint = vec3(0.40, 0.35, 0.42);
uniform vec3 soil_tint = vec3(0.95, 0.90, 0.84);
uniform vec3 rock_tint = vec3(1.75, 1.95, 2.0);
uniform vec3 sand_tint = vec3(0.80, 0.86, 1.05);
uniform vec3 stones_tint = vec3(0.95, 1.0, 0.98);
uniform vec3 meadow : source_color = vec3(0.245, 0.345, 0.12);   // what standing grass adds up to from far off
uniform vec3 meadow_dry : source_color = vec3(0.38, 0.385, 0.19);
uniform vec4 pond = vec4(0.0, -1000.0, 0.0, 1.0); // its middle, at its surface, and how far it reaches
uniform vec4 aim = vec4(0.0, -10000.0, 0.0, 0.0); // where a tool would work, and how far out: lit as a ring
uniform float aim_flat = 0.0; // 1: the tool works on a level, so the ring is by distance along the ground
uniform float grain = 1.0; // broad light and dark patches that hide the pictures repeating
uniform float relief = 1.0; // how strongly the normal maps shade; 0 for none
uniform float glints = 1.0; // the sparkle of single grains in sand, rock and wet ground
uniform float roof_dark = 0.7; // how much of the sky's light is left under a roof
uniform float seam = 0.18; // how much height decides a join between materials; small is sharp

#include "terrain_canopy.gdshaderinc"
#include "terrain_shore.gdshaderinc"
#include "terrain_land.gdshaderinc"
uniform vec4 ore_show = vec4(0.0); // for looking at ore without finding a seam: so much of each in all the rock
// Where the rock was lately cut, and how long ago (w: 0 just now, 1 long enough for lichen to have come back).
uniform vec4 fresh[8];
uniform float lichen = 1.0; // how much of it there is under ground; 0 for none
varying vec3 world_pos;
varying vec3 world_normal;
varying float roofed;
varying vec4 ore;   // how much of the rock here is coal, bronze, silver, gold
varying float gem;  // and diamond
varying vec2 built; // how much cut stone, and how much timber

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

// Smooth noise, read from a picture of random dots (`noise_map`, 256 across, set by terrain_demo.gd): one
// reading where working it out took four hashes, and the ground asks for it some two dozen times a dot. The
// machine's own blend between dots is straight; easing where it is read makes it the smooth one.
global uniform sampler2D noise_map : repeat_enable, filter_linear;

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * (3.0 - 2.0 * f);
	return textureLod(noise_map, (i + u + 0.5) * (1.0 / 256.0), 0.0).r;
}

// The same through all three directions, for what must not show which way a wall faces.
float noise3(vec3 p) {
	float k = floor(p.y);
	float f = p.y - k;
	f = f * f * (3.0 - 2.0 * f);
	return mix(noise(p.xz + k * vec2(37.0, 17.0)), noise(p.xz + (k + 1.0) * vec2(37.0, 17.0)), f);
}

#include "res://scripts/terrain_rain.gdshaderinc"
#define HAS_NOISE_MAP
#include "terrain_cloud.gdshaderinc"
varying float under_cloud;

float mottle(vec2 p) {
	return noise(p * 0.07) * 0.6 + noise(p * 0.31) * 0.4;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	under_cloud = cloud_lit(world_pos.xz);
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	roofed = UV.x;
	gem = UV.y;
	ore = CUSTOM0 + ore_show;
	built = UV2;
}

// One material seen from the up to three sides that face this point. The slopes of the position
// are passed in because they cannot be worked out inside a branch.
void layer(sampler2D colour, sampler2D normal, sampler2D orh, float span, vec3 p, vec3 px, vec3 py, vec3 side, vec3 n,
		out vec3 c, out vec3 bent, out vec3 o) {
	c = vec3(0.0);
	bent = vec3(0.0);
	o = vec3(0.0);
	float k = 1.0 / span;
	if (side.y > 0.02) {
		vec2 uv = p.xz * k;
		vec2 dx = px.xz * k;
		vec2 dy = py.xz * k;
		vec2 t = textureGrad(normal, uv, dx, dy).xy * 2.0 - 1.0;
		c += textureGrad(colour, uv, dx, dy).rgb * side.y;
		o += textureGrad(orh, uv, dx, dy).rgb * side.y;
		// Red leans along the picture's width, green up the picture, which is back along its height.
		bent += normalize(vec3(n.x + t.x * relief, n.y, n.z - t.y * relief)) * side.y;
	}
	if (side.x > 0.02) {
		vec2 uv = vec2(p.z, -p.y) * k;
		vec2 dx = vec2(px.z, -px.y) * k;
		vec2 dy = vec2(py.z, -py.y) * k;
		vec2 t = textureGrad(normal, uv, dx, dy).xy * 2.0 - 1.0;
		c += textureGrad(colour, uv, dx, dy).rgb * side.x;
		o += textureGrad(orh, uv, dx, dy).rgb * side.x;
		bent += normalize(vec3(n.x, n.y + t.y * relief, n.z + t.x * relief)) * side.x;
	}
	if (side.z > 0.02) {
		vec2 uv = vec2(p.x, -p.y) * k;
		vec2 dx = vec2(px.x, -px.y) * k;
		vec2 dy = vec2(py.x, -py.y) * k;
		vec2 t = textureGrad(normal, uv, dx, dy).xy * 2.0 - 1.0;
		c += textureGrad(colour, uv, dx, dy).rgb * side.z;
		o += textureGrad(orh, uv, dx, dy).rgb * side.z;
		bent += normalize(vec3(n.x + t.x * relief, n.y + t.y * relief, n.z)) * side.z;
	}
}

// A material near to, and far off the same picture several times the size: the two cross over in between.
void both(sampler2D colour, sampler2D normal, sampler2D orh, float span, vec3 p, vec3 px, vec3 py, vec3 side, vec3 n, float off,
		out vec3 c, out vec3 bent, out vec3 o) {
	c = vec3(0.0);
	bent = vec3(0.0);
	o = vec3(0.0);
	if (off < 0.98) {
		layer(colour, normal, orh, span, p, px, py, side, n, c, bent, o);
	}
	if (off > 0.02) {
		vec3 c2; vec3 b2; vec3 o2;
		layer(colour, normal, orh, span * 4.7, p + vec3(3.7, 1.3, 8.1), px, py, side, n, c2, b2, o2);
		c = mix(c, c2, off);
		bent = mix(bent, b2, off);
		o = mix(o, o2, off);
	}
}

void fragment() {
	float worms = 0.0; // glow-worms on a cave's roof: worked out with the rock, lit at the end
	vec3 n = normalize(world_normal);
	vec3 side = abs(n);
	side = pow(side, vec3(6.0));
	side /= side.x + side.y + side.z;
	vec3 px = dFdx(world_pos);
	vec3 py = dFdy(world_pos);
	float m = mottle(world_pos.zy) * side.x + mottle(world_pos.xz) * side.y + mottle(world_pos.xy) * side.z;
	float fine = noise(world_pos.xz * 1.9 + world_pos.y * 1.3);
	float away = distance(world_pos, CAMERA_POSITION_WORLD);
	float off = smoothstep(16.0, 30.0, away); // past the crossing, only the one size is paid for

	vec4 w = max(COLOR, vec4(0.0));
	// The edge between two materials wanders, and is not the line the ground was made with.
	w *= 1.0 + (vec4(m, 1.0 - m, fine, 1.0 - fine) - 0.5) * 0.9;
	// Grass does not hold on steep ground or under an overhang: it gives way to stony earth, then rock.
	float ragged = noise(world_pos.xz * 0.8 + world_pos.y * 0.5) * 0.5 + noise(world_pos.xz * 3.7 + world_pos.y * 2.1) * 0.3 + fine * 0.2;
	// Wide and ragged: narrower, the turf's edge on dug or slumped ground followed the mesh's own triangles.
	float steep = smoothstep(0.18, 0.46, 1.0 - n.y + (ragged - 0.5) * 0.5);
	float slip = w.r * steep;
	float stones = slip * (1.0 - smoothstep(0.45, 0.9, steep)) + w.g * smoothstep(0.42, 0.62, m) * 0.8;
	// To rock only where the ground there is rock: a cliff's turf ends on its stone, but the lip of a hole dug in
	// a meadow is turf over earth, and showed a band of grey rock that was never there.
	float rocky = smoothstep(0.02, 0.2, w.b);
	float bared = slip * smoothstep(0.45, 0.9, steep);
	w.b += bared * rocky;
	w.g += bared * (1.0 - rocky);
	w.r -= slip;
	w.g *= 1.0 - smoothstep(0.42, 0.62, m) * 0.8;
	// Between turf and sand lies a strip of earth and stones.
	float strip = min(w.r, w.a) * 2.6;
	stones += strip * smoothstep(0.3, 0.7, fine);
	w.g += strip * (1.0 - smoothstep(0.3, 0.7, fine)) * 0.7;
	// Turf worn thin here and there.
	// Thin, and dry: mostly still turf, yellowed, with earth showing through only at the heart of a patch. (All
	// of it earth made pale blobs with cut edges, lying about a meadow like stepping stones.)
	float thin = smoothstep(0.66, 0.84, noise(world_pos.xz * 0.23 + 11.0) * 0.6 + fine * 0.4);
	float worn = thin * smoothstep(0.7, 1.1, thin * (0.6 + fine * 0.8)) * 0.3 * w.r;
	w.r -= worn;
	w.g += worn;
	// Under a roof: no turf, and the floor is trodden earth and fallen stone where the walls are bare rock.
	float cover = smoothstep(0.25, 0.75, roofed + (fine - 0.5) * 0.25);
	float unlit = w.r * cover;
	w.r -= unlit;
	w.g += unlit;
	float floored = w.b * cover * smoothstep(0.45, 0.75, n.y + (ragged - 0.5) * 0.3) * 0.88;
	float rubble = smoothstep(0.35, 0.65, noise(world_pos.xz * 0.37 + 23.0) * 0.6 + fine * 0.4);
	w.b -= floored;
	w.g += floored * (1.0 - rubble);
	stones += floored * rubble;
	float whole = max(w.r + w.g + w.b + w.a + stones, 0.001);
	w /= whole;
	stones /= whole;

	vec3 c0 = vec3(0.0); vec3 c1 = vec3(0.0); vec3 c2 = vec3(0.0); vec3 c3 = vec3(0.0); vec3 c4 = vec3(0.0);
	vec3 b0 = vec3(0.0); vec3 b1 = vec3(0.0); vec3 b2 = vec3(0.0); vec3 b3 = vec3(0.0); vec3 b4 = vec3(0.0);
	vec3 o0 = vec3(0.0); vec3 o1 = vec3(0.0); vec3 o2 = vec3(0.0); vec3 o3 = vec3(0.0); vec3 o4 = vec3(0.0);
	// Most of the ground is one or two materials, so most of it pays for no more.
	const float LEAST = 0.08;
	float mossy = w.b * smoothstep(0.66, 0.86, n.y + (ragged - 0.5) * 0.5) * 0.8 * (1.0 - cover);
	if (max(w.r, mossy) > LEAST) { both(grass_colour, grass_normal, grass_orh, spans.x, world_pos, px, py, side, n, off, c0, b0, o0); c0 *= grass_tint * mix(vec3(1.0), vec3(1.10, 0.98, 0.70), thin * 0.7); }
	if (w.g > LEAST) { both(soil_colour, soil_normal, soil_orh, spans.y, world_pos, px, py, side, n, off, c1, b1, o1); c1 *= soil_tint; }
	if (w.b > LEAST) {
		// Rock is laid two ways, at two sizes, in patches: down a tunnel or along a cliff no stretch is the
		// one picture over and over. Only where the patches meet are both paid for.
		float lay = smoothstep(0.40, 0.60, noise3(world_pos * 0.15 + 3.0) * 0.75 + m * 0.25);
		float rock_off = smoothstep(45.0, 70.0, away);
		if (rock_off < 0.98) {
			if (lay < 0.98) {
				layer(rock_colour, rock_normal, rock_orh, spans.z, world_pos, px, py, side, n, c2, b2, o2);
			}
			if (lay > 0.02) {
				vec3 ca; vec3 ba; vec3 oa;
				layer(rock_colour, rock_normal, rock_orh, spans.z * 1.73, world_pos.zyx * vec3(1.0, 1.0, -1.0) + vec3(11.3, 5.7, 2.9), px.zyx * vec3(1.0, 1.0, -1.0), py.zyx * vec3(1.0, 1.0, -1.0), side.zyx, n.zyx * vec3(1.0, 1.0, -1.0), ca, ba, oa);
				c2 = mix(c2, ca, lay);
				b2 = mix(b2, ba.zyx * vec3(-1.0, 1.0, 1.0), lay);
				o2 = mix(o2, oa, lay);
			}
		}
		if (rock_off > 0.02) {
			vec3 ca; vec3 ba; vec3 oa;
			layer(rock_colour, rock_normal, rock_orh, spans.z * 4.7, world_pos + vec3(3.7, 1.3, 8.1), px, py, side, n, ca, ba, oa);
			c2 = mix(c2, ca, rock_off);
			b2 = mix(b2, ba, rock_off);
			o2 = mix(o2, oa, rock_off);
		}
		c2 *= rock_tint;
	}
	if (w.a > LEAST) { both(sand_colour, sand_normal, sand_orh, spans.w, world_pos, px, py, side, n, off, c3, b3, o3); c3 *= sand_tint; }
	if (stones > LEAST) { both(stones_colour, stones_normal, stones_orh, stones_span, world_pos, px, py, side, n, off, c4, b4, o4); c4 *= stones_tint; }
	// Standing grass seen from far off is a colour of its own, lusher and drier in patches, and the blades near to match it.
	vec3 field = mix(meadow, meadow_dry, smoothstep(0.35, 0.7, noise(world_pos.xz * 0.045 + 5.0) * 0.6 + m * 0.4));
	// On the moor it is heath: dark and brown, in bloom in patches, and never a green field from far off.
	float heath = smoothstep(0.3, 0.62, moor_at(world_pos.xz) + (noise(world_pos.xz * 0.06 + 9.0) - 0.5) * 0.5);
	if (heath > 0.0) {
		vec3 heather = mix(vec3(0.115, 0.088, 0.05), vec3(0.155, 0.075, 0.125), smoothstep(0.38, 0.68, noise(world_pos.xz * 0.09 + 21.0)));
		field = mix(field, heather, heath * 0.88);
		c0 = mix(c0, dot(c0, vec3(0.34)) * vec3(1.3, 0.95, 0.72), heath * 0.75);
	}
	c0 = mix(c0, field * (0.7 + 0.6 * o0.b), mix(0.3, 0.88, smoothstep(6.0, 60.0, away)));
	// Underfoot it is a mat of blades and the dark between them, not a green felt: the photograph's own relief
	// taken further, its hollows near black.
	c0 *= mix(vec3(1.0), mix(0.36, 1.0, smoothstep(0.25, 0.8, o0.b)) * vec3(0.8, 0.95, 0.72), 1.0 - smoothstep(4.0, 30.0, away));
	// Close to, the turf is seen between the blades that stand on it, and they keep the sun off it.
	c0 *= mix(vec3(0.5, 0.64, 0.46), vec3(1.0), smoothstep(5.0, 45.0, away));
	// Under trees the turf gives way to what falls from them: last year's leaves, twigs and bare earth, thickest
	// under the crowns and thinning to grass at the wood's edge.
	float shaded = canopy(world_pos.xz) * (1.0 - cover);
	float litter = smoothstep(0.22, 0.62, shaded + (fine - 0.5) * 0.3 + (m - 0.5) * 0.25);
	if (litter > 0.02 && w.r > LEAST) {
		vec3 cl; vec3 bl; vec3 ol;
		both(litter_colour, litter_normal, litter_orh, 3.4, world_pos, px, py, side, n, off, cl, bl, ol);
		// The photograph is of autumn: under summer trees last year's leaves have gone dull and dark.
		cl = mix(vec3(dot(cl, vec3(0.3333))), cl, 0.42) * litter_tint;
		c0 = mix(c0, cl, litter);
		b0 = normalize(mix(b0, bl, litter));
		o0 = mix(o0, ol, litter);
	}
	// Moss sits in the hollows of the rock, on what faces the sky.
	float moss = mossy / max(w.b, 0.001) * smoothstep(0.75, 0.35, o2.b);
	c2 = mix(c2, c0 * 0.8, moss * 0.85);
	o2.g = mix(o2.g, 0.95, moss);

	// Rock keeps its cracks dark and its edges worn pale, or a low sun makes clay of it.
	c2 *= mix(0.45, 1.25, smoothstep(0.15, 0.75, o2.b)) * mix(0.8, 1.15, noise(vec2(world_pos.y * 1.7 + m * 3.0, 4.0)));
	float wet = 0.0;
	if (w.b > LEAST) {
		// Its beds: warmer, iron-stained courses and paler, colder ones, lying near level and wandering.
		float drift = noise3(world_pos * 0.045 + 17.0);
		float bed = noise(vec2(world_pos.y * 0.55 + drift * 4.0 + m * 1.5, drift * 3.0));
		c2 *= mix(vec3(1.07, 0.99, 0.89), vec3(0.93, 0.99, 1.06), drift) * mix(0.86, 1.10, bed);
		c2 = mix(c2, c2 * vec3(1.25, 0.94, 0.70), smoothstep(0.70, 0.86, bed) * 0.35);
		// Where water comes down a cave's wall the rock is dark, and shines.
		float streak = smoothstep(0.52, 0.72, noise(vec2(world_pos.x * 0.9 + world_pos.z * 0.6, world_pos.y * 0.07)) * 0.7 + noise3(world_pos * 0.09) * 0.3);
		wet = streak * cover * max(1.0 - smoothstep(0.3, 0.7, abs(n.y)), 0.35);
		c2 *= mix(1.0, 0.55, wet);
		// Under ground, rock that has stood a while is not clean: pale grey-green crusts of lichen in patches,
		// rust-yellow ones among them, and a dark green film where it is damp. Newly cut rock is bare, and they
		// come back over it slowly, from the edges of the cut in.
		if (cover * lichen > 0.01) {
			float old = 1.0;
			for (int i = 0; i < 8; i++) {
				old *= mix(fresh[i].w, 1.0, smoothstep(2.0, 5.0, distance(world_pos, fresh[i].xyz) + (fine - 0.5)));
			}
			float grown = cover * lichen * old;
			// Glow-worms: blue-green points in clusters on the undersides, where it is damp and long undisturbed.
			vec3 cell = floor(world_pos * 14.0);
			float point = step(0.988, fract(sin(dot(cell, vec3(12.9898, 78.233, 37.719))) * 43758.5453));
			point *= smoothstep(0.42, 0.12, length(fract(world_pos * 14.0) - 0.5)); // a round soft point, not its cell
			worms = point * smoothstep(0.62, 0.74, noise3(world_pos * 0.22 + 91.0)) * smoothstep(-0.2, -0.7, n.y) * grown;
			float big = noise3(world_pos * 0.35 + 31.0);
			float small = noise3(world_pos * 2.3 + 7.0);
			float speck = noise3(world_pos * 9.0 + 3.0);
			// Crusts with ragged edges, eaten into by the grain of the rock; the rust ones small, in rosettes.
			float crust = smoothstep(0.50, 0.56, big * 0.55 + small * 0.25 + speck * 0.2) * smoothstep(0.2, 0.55, o2.b) * grown * (1.0 - wet);
			float rust = smoothstep(0.60, 0.64, noise3(world_pos * 3.1 + 53.0) * 0.55 + speck * 0.45) * smoothstep(0.45, 0.6, big) * smoothstep(0.3, 0.6, o2.b) * grown * (1.0 - wet);
			float film = smoothstep(0.35, 0.7, noise3(world_pos * 0.6 + 11.0)) * wet * old * lichen;
			float lum = dot(c2, vec3(0.34));
			c2 = mix(c2, lum * vec3(1.18, 1.32, 1.02) * 1.35, crust * 0.8);
			c2 = mix(c2, lum * vec3(1.7, 1.3, 0.55), rust * 0.7);
			c2 = mix(c2, lum * vec3(0.55, 0.95, 0.45), film * 0.6);
			o2.g = mix(o2.g, 0.97, max(crust, rust) * 0.8);
		}
	}
	b3 = mix(normalize(b3 + n * 0.001), n, 0.45);
	// The join: each material's share plus its height, and only those near the top one show.
	vec4 lift = vec4(o0.b, o1.b, o2.b, o3.b) * 0.6 + w;
	lift = mix(vec4(-1.0), lift, step(vec4(LEAST), w));
	float lift4 = stones > LEAST ? o4.b * 0.6 + stones : -1.0;
	float top = max(max(max(lift.x, lift.y), max(lift.z, lift.w)), lift4) - seam;
	vec4 share = max(lift - top, vec4(0.0));
	float share4 = max(lift4 - top, 0.0);
	float all = share.x + share.y + share.z + share.w + share4;
	share /= all;
	share4 /= all;

	vec3 colour = c0 * share.x + c1 * share.y + c2 * share.z + c3 * share.w + c4 * share4;
	vec3 o = o0 * share.x + o1 * share.y + o2 * share.z + o3 * share.w + o4 * share4;
	vec3 bent = normalize(b0 * share.x + b1 * share.y + b2 * share.z + b3 * share.w + b4 * share4);

	// What is built lies over whatever the ground would have been: masonry in courses, boards along the wall.
	float laid = 0.0;
	if (max(built.x, built.y) > 0.02) {
		// A wall is drawn along itself: the ground is turned, by eighths, until the wall faces down one axis, so
		// a wall across the grid has its courses whole and not two pictures of them laid over each other.
		float way = length(n.xz) > 0.5 ? round(atan(n.z, n.x) / 0.7853982) * 0.7853982 : 0.0;
		mat3 turn = mat3(vec3(cos(way), 0.0, -sin(way)), vec3(0.0, 1.0, 0.0), vec3(sin(way), 0.0, cos(way)));
		vec3 bp = turn * world_pos;
		vec3 bpx = turn * px;
		vec3 bpy = turn * py;
		vec3 bn = turn * n;
		vec3 bside = pow(abs(bn), vec3(6.0));
		bside /= bside.x + bside.y + bside.z;
		float stone = smoothstep(0.4, 0.6, built.x);
		float wood = smoothstep(0.4, 0.6, built.y) * (1.0 - stone);
		vec3 cb = vec3(0.0); vec3 bb = n; vec3 ob = vec3(1.0, 0.8, 0.5);
		if (stone > 0.01) {
			vec3 c; vec3 b; vec3 oo;
			layer(brick_colour, brick_normal, brick_orh, 3.2, bp, bpx, bpy, bside, bn, c, b, oo);
			b = b * turn;
			// The photograph is of a warm sandstone in evening light: cooler and plainer here, joints kept dark.
			c = mix(vec3(dot(c, vec3(0.3, 0.55, 0.15))), c, 0.6);
			cb = c * brick_tint * mix(0.55, 1.15, smoothstep(0.1, 0.6, oo.b));
			bb = b;
			ob = oo;
		}
		if (wood > 0.01) {
			vec3 c; vec3 b; vec3 oo;
			layer(timber_colour, timber_normal, timber_orh, 2.6, bp, bpx, bpy, bside, bn, c, b, oo);
			b = b * turn;
			float both_laid = max(stone + wood, 0.001);
			cb = (cb * stone + c * timber_tint * wood) / both_laid;
			bb = normalize(bb * stone + b * wood);
			ob = (ob * stone + oo * wood) / both_laid;
		}
		laid = clamp(stone + wood, 0.0, 1.0);
		colour = mix(colour, cb, laid);
		o = mix(o, ob, laid);
		bent = normalize(mix(bent, bb, laid));
	}

	// Damp by the water: darker and smoother, fading as the ground rises from it.
	float damp = (1.0 - smoothstep(0.05, 0.75, world_pos.y - pond.y + (fine - 0.5) * 0.3)) * step(distance(world_pos.xz, pond.xz), pond.w);
	// And by the country's lakes, rivers and sea: a band of wet ground along the water's edge, darkest at it.
	float over_water = world_pos.y - shore_level(world_pos.xz);
	if (over_water < 2.0) {
		damp = max(damp, (1.0 - smoothstep(0.03, 0.5, over_water + (fine - 0.5) * 0.22)) * mix(0.3, 1.0, smoothstep(-0.25, 0.0, over_water)));
	}
	colour *= mix(vec3(1.0), vec3(0.42, 0.40, 0.38), damp);

	// Rain: what is open to the sky darkens and takes a shine as it soaks, turf least; and water stands in the
	// hollows of level ground, a few at first and more the longer it rains, each a mirror with rings on it.
	float soak = 0.0;
	float pool = 0.0;
	vec2 rings = vec2(0.0);
	if (weather_wet > 0.003) {
		float open = (1.0 - cover) * smoothstep(-0.15, 0.35, n.y);
		soak = weather_wet * open;
		float level_ground = smoothstep(0.965, 0.992, n.y);
		if (level_ground * open > 0.0) {
			float hollows = noise(world_pos.xz * 0.21 + 31.0) * 0.55 + noise(world_pos.xz * 0.63 + 7.0) * 0.30 + (1.0 - o.b) * 0.15;
			float brim = mix(0.86, 0.50, weather_wet);
			pool = smoothstep(brim, brim + 0.035, hollows) * level_ground * open * smoothstep(0.08, 0.3, weather_wet) * (1.0 - share.x * 0.45);
			if (pool > 0.01 && weather_rain > 0.01 && away < 45.0) {
				rings = rain_rings(world_pos.xz) * (1.0 - smoothstep(25.0, 45.0, away));
			}
		}
		colour *= mix(1.0, mix(0.58, 0.80, share.x), soak);
		colour = mix(colour, colour * vec3(0.42, 0.44, 0.46), pool);
		bent = normalize(mix(bent, vec3(rings.x * 0.35, 1.0, rings.y * 0.35), pool));
	}

	ALBEDO = colour * mix(1.0, 0.72 + m * 0.56, grain);
	EMISSION = strange_glow(world_pos, (1.0 - cover) * smoothstep(0.1, 0.7, n.y));
	EMISSION += vec3(0.25, 0.9, 0.75) * worms * (0.5 + 0.3 * sin(TIME * 0.8 + world_pos.x * 3.0 + world_pos.z * 2.0));
	// What is mined. A seam is not a painted stripe: coal lies in beds parted by stone, the metals run through
	// the rock in veins and blebs, and diamonds are single crystals in a dark, bluish ground.
	float metal = 0.0;
	float shine = -1.0; // a roughness of its own, where there is ore
	float any = max(max(max(ore.x, ore.y), max(ore.z, ore.w)), gem);
	if (any > 0.03) {
		float coarse = noise3(world_pos * 1.1 + 40.0);
		float fleck = noise3(world_pos * 9.0);
		// Thin lines that wander and branch: where two fields of noise cross their middles.
		float line_a = 1.0 - abs(noise3(world_pos * 2.6 + coarse * 1.2) * 2.0 - 1.0);
		// Coal: nearly all of the bed, black with a dull gleam on its cleats, thin partings of stone through it.
		float parting = smoothstep(0.04, 0.12, abs(fract(world_pos.y * 2.1 + coarse * 0.8) - 0.5));
		float coal = smoothstep(0.22, 0.42, ore.x + (coarse - 0.5) * 0.25) * mix(0.55, 1.0, parting);
		colour = mix(colour, vec3(0.016, 0.016, 0.02) * (0.5 + fleck * 1.1), coal);
		shine = mix(shine, mix(0.30, 0.62, fleck), step(0.5, coal));
		// The metals are native metal in the rock: solid ribs along the veins, swelling into nuggets, each a
		// crowd of small bright faces that lie their own way and so catch the light one after another.
		float broad = 1.0 - abs(noise3(world_pos * 1.3 + coarse * 0.8 + 7.0) * 2.0 - 1.0);
		float rib = smoothstep(0.84, 0.90, broad + (fleck - 0.5) * 0.06);
		float lump = smoothstep(0.60, 0.66, noise3(world_pos * 3.6 + 55.0) * 0.7 + broad * 0.3);
		float native = max(rib, lump);
		// Bronze: its ore stains the rock green where it has weathered, round the brown metal.
		float in_bronze = smoothstep(0.2, 0.4, ore.y + (coarse - 0.5) * 0.2);
		float stain = in_bronze * smoothstep(0.48, 0.70, noise3(world_pos * 3.4 + 9.0) * 0.6 + fleck * 0.4) * 0.28;
		colour = mix(colour, colour * vec3(0.45, 1.05, 0.85) + vec3(0.01, 0.05, 0.04), stain);
		float bronze = in_bronze * native;
		float silver = smoothstep(0.2, 0.4, ore.z) * native;
		float gold = smoothstep(0.2, 0.4, ore.w) * native;
		// The colours metals reflect, not paint: there is no other colour to a metal.
		vec3 tint = vec3(0.58, 0.37, 0.13) * bronze + vec3(0.78, 0.80, 0.84) * silver + vec3(1.0, 0.60, 0.12) * gold;
		float bright = max(bronze, max(silver, gold));
		if (bright > 0.01) {
			tint /= bronze + silver + gold;
			colour = mix(colour, tint, bright);
			metal = bright * 0.92;
			// Bronze does not stay bright: verdigris creeps over it in patches and dulls it, the bare metal
			// showing dark gold between.
			float patina = bronze * smoothstep(0.56, 0.68, noise3(world_pos * 7.0 + 90.0) * 0.65 + fleck * 0.35);
			colour = mix(colour, vec3(0.07, 0.20, 0.16) * (0.6 + fleck * 0.7), patina * 0.85);
			metal *= 1.0 - patina * 0.9; // not quite a mirror: a little of its own colour whatever the sky is doing
			// A crowd of small crystal faces, each lying its own way, too small and too crooked to read as a grid.
			vec3 at = (world_pos + (vec3(noise3(world_pos * 6.0), noise3(world_pos.yzx * 6.0 + 9.0), noise3(world_pos.zxy * 6.0 + 4.0)) - 0.5) * 0.35) * 38.0;
			at = vec3(at.x * 0.8 - at.z * 0.6, at.y + at.x * 0.37, at.z * 0.8 + at.x * 0.6);
			vec3 cellf = floor(at);
			vec3 face = vec3(hash(cellf.xy + cellf.z * 7.0), hash(cellf.yz + cellf.x * 13.0), hash(cellf.zx + cellf.y * 5.0)) - 0.5;
			bent = normalize(bent + face * 0.8 * bright);
			shine = mix(shine, 0.18 + fleck * 0.16 + bronze * 0.14 + patina * 0.4, step(0.5, bright));
			// Underground there is no sky for it to mirror, so it is given a little of one: a gleam where a face
			// looks back along the eye, as a lamp or a far opening would put there.
			vec3 eye = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
			float gleam = pow(max(dot(bent, eye), 0.0), 5.0);
			EMISSION += tint * bright * (0.006 + gleam * 0.035);
		}
		// Diamond: the ground it lies in is dark and blue, the stones themselves few, small and bright.
		float blue = smoothstep(0.15, 0.4, gem);
		colour = mix(colour, colour * vec3(0.40, 0.48, 0.64), blue);
		vec3 cell = floor(world_pos * 16.0);
		vec3 in_cell = fract(world_pos * 16.0) - 0.5;
		float chosen = step(0.972, hash(cell.xz + cell.y * 17.0));
		float stone = chosen * blue * (1.0 - smoothstep(0.22, 0.40, length(in_cell) + hash(cell.zy) * 0.12));
		float facet = pow(max(dot(normalize(vec3(hash(cell.xy), 1.0, hash(cell.zy)) - vec3(0.5, 0.0, 0.5)), normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz)), 0.0), 6.0);
		colour = mix(colour, vec3(0.80, 0.95, 1.0), stone);
		shine = mix(shine, 0.05, stone);
		ALBEDO = colour * mix(1.0, 0.85 + m * 0.3, grain);
		EMISSION += vec3(0.55, 0.85, 1.0) * stone * (0.06 + facet * 0.9);
	}
	METALLIC = metal;
	NORMAL = normalize((VIEW_MATRIX * vec4(bent, 0.0)).xyz);
	wet *= share.z;
	ROUGHNESS = mix(mix(max(o.g, 0.7), 0.5, damp), 0.4, wet);
	ROUGHNESS = mix(mix(ROUGHNESS, mix(0.30, 0.62, share.x), soak), 0.03, pool);
	ROUGHNESS = mix(ROUGHNESS, 0.55, smoothstep(snow_line, snow_line + 14.0, world_pos.y) * smoothstep(0.7, 0.82, n.y) * (1.0 - cover));
	if (shine >= 0.0) {
		ROUGHNESS = min(ROUGHNESS, shine);
	}
	// Little of the sky's light finds its way under a roof.
	AO = o.r * mix(1.0, 0.6 + 0.4 * o.b, 0.7) * mix(1.0, roof_dark, cover) * mix(1.0, wood_dark, shaded);
	// A stone keeps the light off the ground at its foot.
	float stone_shade = smoothstep(0.0, 0.75, by_stone(world_pos.xz));
	AO *= mix(1.0, 0.35, stone_shade);
	ALBEDO *= mix(1.0, 0.62, stone_shade) * under_cloud;
	// Snow lies on the high ground (190 up: `terrain_demo.gd` SNOW_LINE), ragged at its foot, on what is flat
	// enough to hold it and open to the sky.
	float lying = smoothstep(snow_line - 14.0, snow_line + 14.0, world_pos.y + (m - 0.5) * 22.0 + (fine - 0.5) * 6.0) * smoothstep(0.62, 0.82, n.y + (fine - 0.5) * 0.12) * (1.0 - cover);
	ALBEDO = mix(ALBEDO, vec3(0.60, 0.63, 0.69) * (0.9 + 0.1 * fine) * under_cloud, lying);
	AO_LIGHT_AFFECT = 0.4;
	// Turf is all small shadows, and does not shine however low the sun.
	// Under a roof there is no sky to shine back off the rock, wet or dry.
	SPECULAR = (mix(0.3, 0.06, share.x) + damp * 0.2 + wet * 0.12 + soak * 0.15) * mix(1.0, 0.22, cover);
	SPECULAR = mix(SPECULAR, 0.55, pool);
	if (shine >= 0.0) {
		SPECULAR = max(SPECULAR, 0.5); // ore shines under a roof as in the open: it is the lamp it answers to
	}
	// Glints: here and there a grain lies like a little mirror, its own way up. It is lit as one, so it flashes only
	// where the sun reaches and at the one angle that suits it. Grains are taken about two pixels across however far
	// off they are, so they neither swim nor drown.
	float grainy = (share.w * 0.35 + share.z * 0.05 + share4 * 0.10 + damp * 0.4 + wet * 0.25) * (1.0 - pool) * glints * (1.0 - smoothstep(25.0, 60.0, away));
	if (grainy > 0.05) {
		vec3 lie = side.y > 0.5 ? world_pos.xzy : (side.x > 0.5 ? world_pos.zyx : world_pos.xyz);
		vec3 lx = side.y > 0.5 ? px.xzy : (side.x > 0.5 ? px.zyx : px);
		vec3 ly = side.y > 0.5 ? py.xzy : (side.x > 0.5 ? py.zyx : py);
		float cell = max(exp2(ceil(log2(max(length(lx.xy), length(ly.xy)) * 1.4))), 0.004);
		vec2 id = floor(lie.xy / cell);
		float pick = hash(fract(id * 0.01371) * 91.7 + 3.1);
		if (pick > 1.0 - 0.035 * grainy) {
			vec2 tilt = vec2(hash(fract(id * 0.0173) * 77.1 + 1.7), hash(fract(id * 0.0119) * 83.3 + 5.9)) - 0.5;
			vec3 facet = normalize(bent + vec3(tilt.x, 0.0, tilt.y) * 1.5);
			NORMAL = normalize((VIEW_MATRIX * vec4(facet, 0.0)).xyz);
			ROUGHNESS = 0.16;
			SPECULAR = 0.9;
		}
	}
	if (aim.w > 0.0) {
		float off = mix(distance(world_pos, aim.xyz), distance(world_pos.xz, aim.xz), aim_flat);
		float ring = 1.0 - smoothstep(0.0, 0.03 + aim.w * 0.025, abs(off - aim.w));
		float within = step(off, aim.w);
		ALBEDO = mix(ALBEDO, vec3(1.0, 0.93, 0.74), ring * 0.55 + within * 0.07);
		EMISSION += vec3(1.0, 0.86, 0.55) * (ring * 0.5 + within * 0.035);
	}
}
