shader_type spatial;
render_mode cull_disabled, specular_disabled;
// The cloth over the trader's stall: canvas in broad stripes, hanging slack between its four posts, its edge in
// scallops, the day coming through it from above. (A flat red board was what it was.)

uniform vec3 stripe_a : source_color = vec3(0.36, 0.10, 0.07);
uniform vec3 stripe_b : source_color = vec3(0.54, 0.48, 0.37);
uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable;

varying vec2 at;

void vertex() {
	at = UV;
	// Slack: lowest in the middle, held at the corners, and a little along each edge.
	float u = sin(UV.x * PI);
	float v = sin(UV.y * PI);
	float hang = 0.22 * u * v + 0.07 * (u + v);
	// Ripples along it where the wind lifts it.
	hang += 0.012 * sin(UV.x * 23.0 + TIME * 1.7) * v + 0.02 * sin(UV.y * 9.0 + TIME * 1.1) * u;
	VERTEX.y -= hang;
	NORMAL = normalize(vec3(-0.22 * PI * cos(UV.x * PI) * v / 3.0, 1.0, -0.22 * PI * cos(UV.y * PI) * u / 2.7));
}

void fragment() {
	// Scallops along the front and back edges.
	float edge = min(at.y, 1.0 - at.y);
	if (edge < 0.035 * (0.35 + 0.65 * abs(sin(at.x * PI * 9.0)))) {
		discard;
	}
	float band = smoothstep(0.42, 0.5, abs(fract(at.x * 4.5) - 0.5) * 2.0 * 0.5 + 0.25);
	vec3 colour = mix(stripe_a, stripe_b, band);
	// The weave, and weather: faded and stained unevenly.
	float weave = 0.9 + 0.1 * sin(at.x * 900.0) * sin(at.y * 800.0);
	float worn = texture(noise_map, at * 1.3).r;
	colour *= weave * mix(0.72, 1.08, worn);
	ALBEDO = colour;
	ROUGHNESS = 0.95;
	BACKLIGHT = colour * 0.55;
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
}
