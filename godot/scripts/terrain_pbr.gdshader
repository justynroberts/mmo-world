shader_type spatial;
// The ground, from photographed texture sets: colour, surface normal, and one picture holding
// occlusion (red), roughness (green) and height (blue) for each of grass, soil, rock and sand.
// Laid on from three sides so cliffs and cave walls do not stretch. Where two materials meet, the
// higher one wins, so grass breaks up into soil rather than fading across it.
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

// How many units of ground one copy of each picture covers: grass, soil, rock, sand.
uniform vec4 spans = vec4(2.5, 2.5, 5.0, 3.0);
// Photographed colour is often darker than the ground it came from; these bring each back to a
// believable brightness and can tint it. Above 1 brightens.
uniform vec3 grass_tint = vec3(1.05, 1.15, 0.95);
uniform vec3 soil_tint = vec3(1.5, 1.5, 1.5);
uniform vec3 rock_tint = vec3(1.7, 1.7, 1.75);
uniform vec3 sand_tint = vec3(0.78, 0.76, 0.74);
uniform float grain = 1.0; // broad light and dark patches that hide the pictures repeating
uniform float relief = 1.0; // how strongly the normal maps shade; 0 for none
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

void fragment() {
	vec3 n = normalize(world_normal);
	vec3 side = abs(n);
	side = pow(side, vec3(6.0));
	side /= side.x + side.y + side.z;
	vec3 px = dFdx(world_pos);
	vec3 py = dFdy(world_pos);
	float m = mottle(world_pos.zy) * side.x + mottle(world_pos.xz) * side.y + mottle(world_pos.xy) * side.z;

	vec4 w = max(COLOR, vec4(0.0));
	// Grass does not hold on steep ground or under an overhang: it gives way to soil, then rock.
	float steep = smoothstep(0.30, 0.55, 1.0 - n.y + (m - 0.5) * 0.25);
	w.b += w.r * steep * 0.7;
	w.g += w.r * steep * 0.3;
	w.r *= 1.0 - steep;
	w /= max(w.r + w.g + w.b + w.a, 0.001);

	vec3 c0 = vec3(0.0); vec3 c1 = vec3(0.0); vec3 c2 = vec3(0.0); vec3 c3 = vec3(0.0);
	vec3 b0 = vec3(0.0); vec3 b1 = vec3(0.0); vec3 b2 = vec3(0.0); vec3 b3 = vec3(0.0);
	vec3 o0 = vec3(0.0); vec3 o1 = vec3(0.0); vec3 o2 = vec3(0.0); vec3 o3 = vec3(0.0);
	// Most of the ground is one material, so most of it pays for one.
	const float LEAST = 0.02;
	if (w.r > LEAST) { layer(grass_colour, grass_normal, grass_orh, spans.x, world_pos, px, py, side, n, c0, b0, o0); c0 *= grass_tint; }
	if (w.g > LEAST) { layer(soil_colour, soil_normal, soil_orh, spans.y, world_pos, px, py, side, n, c1, b1, o1); c1 *= soil_tint; }
	if (w.b > LEAST) { layer(rock_colour, rock_normal, rock_orh, spans.z, world_pos, px, py, side, n, c2, b2, o2); c2 *= rock_tint; }
	if (w.a > LEAST) { layer(sand_colour, sand_normal, sand_orh, spans.w, world_pos, px, py, side, n, c3, b3, o3); c3 *= sand_tint; }

	// The join: each material's share plus its height, and only those near the top one show.
	vec4 lift = vec4(o0.b, o1.b, o2.b, o3.b) * step(vec4(LEAST), w) + w;
	lift = mix(vec4(-1.0), lift, step(vec4(LEAST), w));
	float top = max(max(lift.x, lift.y), max(lift.z, lift.w)) - seam;
	vec4 share = max(lift - top, vec4(0.0));
	share /= share.x + share.y + share.z + share.w;

	vec3 colour = c0 * share.x + c1 * share.y + c2 * share.z + c3 * share.w;
	vec3 o = o0 * share.x + o1 * share.y + o2 * share.z + o3 * share.w;
	vec3 bent = normalize(b0 * share.x + b1 * share.y + b2 * share.z + b3 * share.w);

	ALBEDO = colour * mix(1.0, 0.78 + m * 0.44, grain);
	NORMAL = normalize((VIEW_MATRIX * vec4(bent, 0.0)).xyz);
	ROUGHNESS = o.g;
	AO = o.r;
	AO_LIGHT_AFFECT = 0.35;
	SPECULAR = 0.35;
}
