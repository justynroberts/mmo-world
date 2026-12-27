shader_type spatial;
// The ground, from photographed texture sets: colour, surface normal, and one picture holding
// occlusion (red), roughness (green) and height (blue) for each of grass, soil, rock and sand.
// Laid on from three sides so cliffs and cave walls do not stretch. Where two materials meet, the
// higher one wins, so grass breaks up into soil rather than fading across it.
// Laid over those: stony earth where grass gives way, moss on the tops of rocks, bare patches in turf, and
// damp by the water. Each picture is seen again far larger from a distance, so it does not show as tiles.
// COLOR carries how much of grass, soil, rock and sand a vertex is (r, g, b, a).
// terrain_demo.gdshader is the fallback when the pictures are not in the project.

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
uniform float grain = 1.0; // broad light and dark patches that hide the pictures repeating
uniform float relief = 1.0; // how strongly the normal maps shade; 0 for none
uniform float glints = 1.0; // the sparkle of single grains in sand, rock and wet ground
uniform float seam = 0.18; // how much height decides a join between materials; small is sharp

varying vec3 world_pos;
varying vec3 world_normal;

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

float mottle(vec2 p) {
	return noise(p * 0.07) * 0.6 + noise(p * 0.31) * 0.4;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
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
	float steep = smoothstep(0.24, 0.36, 1.0 - n.y + (ragged - 0.5) * 0.24);
	float slip = w.r * steep;
	float stones = slip * (1.0 - smoothstep(0.45, 0.9, steep)) + w.g * smoothstep(0.42, 0.62, m) * 0.8;
	w.b += slip * smoothstep(0.45, 0.9, steep);
	w.r -= slip;
	w.g *= 1.0 - smoothstep(0.42, 0.62, m) * 0.8;
	// Between turf and sand lies a strip of earth and stones.
	float strip = min(w.r, w.a) * 2.6;
	stones += strip * smoothstep(0.3, 0.7, fine);
	w.g += strip * (1.0 - smoothstep(0.3, 0.7, fine)) * 0.7;
	// Turf worn thin here and there.
	float worn = smoothstep(0.66, 0.84, noise(world_pos.xz * 0.23 + 11.0) * 0.6 + fine * 0.4) * 0.55 * w.r;
	w.r -= worn;
	w.g += worn;
	float whole = max(w.r + w.g + w.b + w.a + stones, 0.001);
	w /= whole;
	stones /= whole;

	vec3 c0 = vec3(0.0); vec3 c1 = vec3(0.0); vec3 c2 = vec3(0.0); vec3 c3 = vec3(0.0); vec3 c4 = vec3(0.0);
	vec3 b0 = vec3(0.0); vec3 b1 = vec3(0.0); vec3 b2 = vec3(0.0); vec3 b3 = vec3(0.0); vec3 b4 = vec3(0.0);
	vec3 o0 = vec3(0.0); vec3 o1 = vec3(0.0); vec3 o2 = vec3(0.0); vec3 o3 = vec3(0.0); vec3 o4 = vec3(0.0);
	// Most of the ground is one or two materials, so most of it pays for no more.
	const float LEAST = 0.08;
	float mossy = w.b * smoothstep(0.66, 0.86, n.y + (ragged - 0.5) * 0.5) * 0.8;
	if (max(w.r, mossy) > LEAST) { both(grass_colour, grass_normal, grass_orh, spans.x, world_pos, px, py, side, n, off, c0, b0, o0); c0 *= grass_tint; }
	if (w.g > LEAST) { both(soil_colour, soil_normal, soil_orh, spans.y, world_pos, px, py, side, n, off, c1, b1, o1); c1 *= soil_tint; }
	if (w.b > LEAST) { both(rock_colour, rock_normal, rock_orh, spans.z, world_pos, px, py, side, n, smoothstep(45.0, 70.0, away), c2, b2, o2); c2 *= rock_tint; }
	if (w.a > LEAST) { both(sand_colour, sand_normal, sand_orh, spans.w, world_pos, px, py, side, n, off, c3, b3, o3); c3 *= sand_tint; }
	if (stones > LEAST) { both(stones_colour, stones_normal, stones_orh, stones_span, world_pos, px, py, side, n, off, c4, b4, o4); c4 *= stones_tint; }
	// Standing grass seen from far off is a colour of its own, lusher and drier in patches, and the blades near to match it.
	vec3 field = mix(meadow, meadow_dry, smoothstep(0.35, 0.7, noise(world_pos.xz * 0.045 + 5.0) * 0.6 + m * 0.4));
	c0 = mix(c0, field * (0.7 + 0.6 * o0.b), mix(0.45, 0.88, smoothstep(8.0, 60.0, away)));
	// Moss sits in the hollows of the rock, on what faces the sky.
	float moss = mossy / max(w.b, 0.001) * smoothstep(0.75, 0.35, o2.b);
	c2 = mix(c2, c0 * 0.8, moss * 0.85);
	o2.g = mix(o2.g, 0.95, moss);

	// Rock keeps its cracks dark and its edges worn pale, or a low sun makes clay of it.
	c2 *= mix(0.45, 1.25, smoothstep(0.15, 0.75, o2.b)) * mix(0.8, 1.15, noise(vec2(world_pos.y * 1.7 + m * 3.0, 4.0)));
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

	// Damp by the water: darker and smoother, fading as the ground rises from it.
	float damp = (1.0 - smoothstep(0.05, 0.75, world_pos.y - pond.y + (fine - 0.5) * 0.3)) * step(distance(world_pos.xz, pond.xz), pond.w);
	colour *= mix(vec3(1.0), vec3(0.42, 0.40, 0.38), damp);

	ALBEDO = colour * mix(1.0, 0.72 + m * 0.56, grain);
	NORMAL = normalize((VIEW_MATRIX * vec4(bent, 0.0)).xyz);
	ROUGHNESS = mix(max(o.g, 0.7), 0.5, damp);
	AO = o.r * mix(1.0, 0.6 + 0.4 * o.b, 0.7);
	AO_LIGHT_AFFECT = 0.4;
	// Turf is all small shadows, and does not shine however low the sun.
	SPECULAR = mix(0.3, 0.06, share.x) + damp * 0.2;
	// Glints: here and there a grain lies like a little mirror, its own way up. It is lit as one, so it flashes only
	// where the sun reaches and at the one angle that suits it. Grains are taken about two pixels across however far
	// off they are, so they neither swim nor drown.
	float grainy = (share.w * 0.35 + share.z * 0.05 + share4 * 0.10 + damp * 0.4) * glints * (1.0 - smoothstep(25.0, 60.0, away));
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
}
