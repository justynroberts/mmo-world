shader_type spatial;
render_mode cull_disabled;
// Still water: clear at the edge and close up, deepening to its own colour, with a slow ripple on
// it that catches the sky. One level across the whole map.

uniform vec3 shallow : source_color = vec3(0.10, 0.22, 0.20);
uniform vec3 deep : source_color = vec3(0.02, 0.07, 0.09);
uniform float clearness = 0.35; // how see-through it is looking straight down

varying vec3 world_pos;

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

float ripple(vec2 p) {
	return noise(p * 0.9 + vec2(TIME * 0.11, TIME * 0.07)) * 0.6 + noise(p * 2.7 - vec2(TIME * 0.17, -TIME * 0.13)) * 0.4;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// The ripple's slope, as a lean of the surface.
	float e = 0.15;
	float here = ripple(world_pos.xz);
	vec2 slope = vec2(ripple(world_pos.xz + vec2(e, 0.0)) - here, ripple(world_pos.xz + vec2(0.0, e)) - here) / e;
	vec3 lean = normalize(vec3(-slope.x * 0.06, 1.0, -slope.y * 0.06));
	NORMAL = normalize((VIEW_MATRIX * vec4(lean, 0.0)).xyz) * (FRONT_FACING ? 1.0 : -1.0);
	// Looking along it, it mirrors the sky; looking down into it, it shows what is under.
	float glance = pow(1.0 - clamp(dot(normalize(VIEW), NORMAL), 0.0, 1.0), 3.0);
	ALBEDO = mix(shallow, deep, 0.5 + 0.5 * glance);
	ALPHA = mix(1.0 - clearness, 0.96, glance);
	ROUGHNESS = 0.06;
	SPECULAR = 0.6;
	METALLIC = 0.0;
}
