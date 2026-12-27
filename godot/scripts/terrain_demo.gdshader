shader_type spatial;
// The demo ground: colour from what the ground is made of, laid on from three sides so cliffs and
// cave walls do not stretch. A stand-in for real PBR texture sets, which replace the four colours.
// COLOR carries how much of grass, soil, rock and sand a vertex is (r, g, b, a).

uniform vec3 grass : source_color = vec3(0.17, 0.27, 0.08);
uniform vec3 soil : source_color = vec3(0.23, 0.15, 0.09);
uniform vec3 rock : source_color = vec3(0.33, 0.32, 0.30);
uniform vec3 sand : source_color = vec3(0.60, 0.52, 0.36);
uniform float grain = 1.0;
uniform float relief = 1.0; // how deep the fine surface detail looks; 0 for none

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

// Three scales, so nothing repeats near or far.
float mottle(vec2 p) {
	return noise(p * 0.07) * 0.45 + noise(p * 0.9) * 0.35 + noise(p * 7.0) * 0.20;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 n = normalize(world_normal);
	vec3 side = abs(n);
	side = side * side * side;
	side /= side.x + side.y + side.z;
	float m = mottle(world_pos.zy) * side.x + mottle(world_pos.xz) * side.y + mottle(world_pos.xy) * side.z;

	vec4 w = max(COLOR, vec4(0.0));
	// Grass does not hold on steep ground or under an overhang: it gives way to soil, then rock.
	float steep = smoothstep(0.30, 0.55, 1.0 - n.y + (m - 0.5) * 0.25);
	w.b += w.r * steep * 0.7;
	w.g += w.r * steep * 0.3;
	w.r *= 1.0 - steep;
	w /= max(w.r + w.g + w.b + w.a, 0.001);

	// Fine relief: the surface's small ups and downs, as shading. Rock is rough, sand nearly smooth.
	// Near the eye only: further off it is smaller than a pixel and would only shimmer.
	float fine = (noise(world_pos.zy * 3.0) + 0.5 * noise(world_pos.zy * 8.0)) * side.x
		+ (noise(world_pos.xz * 3.0) + 0.5 * noise(world_pos.xz * 8.0)) * side.y
		+ (noise(world_pos.xy * 3.0) + 0.5 * noise(world_pos.xy * 8.0)) * side.z;
	float depth = (0.05 * w.r + 0.08 * w.g + 0.16 * w.b + 0.025 * w.a) * relief * smoothstep(26.0, 6.0, length(VERTEX));
	vec3 dpdx = dFdx(VERTEX);
	vec3 dpdy = dFdy(VERTEX);
	float hx = dFdx(fine * depth);
	float hy = dFdy(fine * depth);
	vec3 r1 = cross(dpdy, NORMAL);
	vec3 r2 = cross(NORMAL, dpdx);
	float det = dot(dpdx, r1);
	if (abs(det) > 1e-9) {
		NORMAL = normalize(abs(det) * NORMAL - sign(det) * (hx * r1 + hy * r2));
	}

	vec3 colour = grass * w.r + soil * w.g + rock * w.b + sand * w.a;
	ALBEDO = colour * mix(1.0, 0.62 + m * 0.76, grain);
	ROUGHNESS = 0.95 * w.r + 0.92 * w.g + mix(0.70, 0.90, m) * w.b + 0.88 * w.a;
	SPECULAR = 0.35;
}
