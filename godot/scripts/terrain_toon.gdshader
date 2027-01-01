shader_type canvas_item;
// For fun (F3): the whole picture as a drawing. Colours flattened into a few bands of light, a little richer,
// and a line of ink wherever the picture changes sharply. It is the picture alone it reads, so water, weather
// and everything else are in it; the words on the screen are drawn over it after.

uniform sampler2D screen : hint_screen_texture, filter_linear, repeat_disable;
uniform float bands = 5.0;   // how many steps of light
uniform float ink = 0.85;    // how dark the lines

vec3 to_hsv(vec3 c) {
	vec4 k = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
	vec4 p = mix(vec4(c.bg, k.wz), vec4(c.gb, k.xy), step(c.b, c.g));
	vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
	float d = q.x - min(q.w, q.y);
	return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + 1e-6)), d / (q.x + 1e-6), q.x);
}

vec3 to_rgb(vec3 c) {
	vec3 p = abs(fract(c.xxx + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
	return c.z * mix(vec3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}

float light_at(vec2 uv) {
	return dot(texture(screen, uv).rgb, vec3(0.299, 0.587, 0.114));
}

void fragment() {
	// A little smoothed first: a meadow is ten thousand edges, and a drawing of one is not.
	vec2 px = SCREEN_PIXEL_SIZE * 1.6;
	vec3 c = texture(screen, SCREEN_UV).rgb * 0.4;
	c += (texture(screen, SCREEN_UV + vec2(px.x, px.y)).rgb + texture(screen, SCREEN_UV + vec2(-px.x, px.y)).rgb
		+ texture(screen, SCREEN_UV + vec2(px.x, -px.y)).rgb + texture(screen, SCREEN_UV + vec2(-px.x, -px.y)).rgb) * 0.15;
	vec3 hsv = to_hsv(c);
	float step_at = hsv.z * bands;
	hsv.z = (floor(step_at) + smoothstep(0.35, 0.65, fract(step_at))) / bands + 0.5 / bands * 0.4;
	hsv.y = min(hsv.y * 1.3 + 0.04, 1.0);
	vec3 flat_colour = to_rgb(hsv);
	// Ink: where the light changes sharply across two dots (Sobel's way of asking).
	vec2 e = SCREEN_PIXEL_SIZE * 1.3;
	float tl = light_at(SCREEN_UV + vec2(-e.x, -e.y));
	float t = light_at(SCREEN_UV + vec2(0.0, -e.y));
	float tr = light_at(SCREEN_UV + vec2(e.x, -e.y));
	float l = light_at(SCREEN_UV + vec2(-e.x, 0.0));
	float r = light_at(SCREEN_UV + vec2(e.x, 0.0));
	float bl = light_at(SCREEN_UV + vec2(-e.x, e.y));
	float b = light_at(SCREEN_UV + vec2(0.0, e.y));
	float br = light_at(SCREEN_UV + vec2(e.x, e.y));
	float gx = (tr + 2.0 * r + br) - (tl + 2.0 * l + bl);
	float gy = (bl + 2.0 * b + br) - (tl + 2.0 * t + tr);
	float edge = smoothstep(0.22, 0.5, length(vec2(gx, gy)));
	COLOR = vec4(mix(flat_colour, flat_colour * 0.12, edge * ink), 1.0);
}
