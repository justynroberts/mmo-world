shader_type canvas_item;
// Rain on the glass: a few drops on the picture when it rains and the eye is out in it, each bending what is
// seen through it, coming, sitting a while, creeping down and going. `wet` is how many (0 none).

uniform sampler2D screen : hint_screen_texture, filter_linear, repeat_disable;
uniform float wet = 0.0;
// Which way the drops run over the glass and how fast (down the screen is +y): down it when looking level,
// hardly at all looking up into the rain, and blown back across it when running. `stretch`: how long-drawn
// they are along that way, 1 for round.
uniform vec2 run = vec2(0.0, 1.0);
uniform float stretch = 1.0;

vec3 hash3(vec2 p) {
	vec3 q = vec3(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)), dot(p, vec2(419.2, 371.9)));
	return fract(sin(q) * 43758.5453);
}

void fragment() {
	float aspect = SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x;
	vec2 bend = vec2(0.0);
	float glint = 0.0;
	for (int layer = 0; layer < 2; layer++) {
		float cells = layer == 0 ? 5.0 : 9.0;
		vec2 p = SCREEN_UV * vec2(aspect, 1.0) * cells + float(layer) * 13.7;
		vec2 cell = floor(p);
		vec3 own = hash3(cell + float(layer) * 31.0);
		// Each lives its own while, and only some cells have one at all: more the harder it rains.
		float turn = TIME * (0.045 + own.x * 0.06) + own.y * 7.0;
		vec3 now = hash3(cell + floor(turn) * 3.1 + float(layer) * 31.0);
		float life = fract(turn);
		float here = step(now.z, wet * (layer == 0 ? 0.22 : 0.4));
		float size = mix(0.07, layer == 0 ? 0.15 : 0.11, now.x) * smoothstep(0.0, 0.06, life) * (1.0 - smoothstep(0.75, 1.0, life));
		// It runs the way the glass has it run, slowly at first and quicker as it goes.
		vec2 at = (now.xy - 0.5) * 0.45 + run * life * life * 0.3 * (0.5 + now.y);
		vec2 from = fract(p) - 0.5 - at;
		float speed = length(run);
		vec2 along = speed > 0.001 ? run / speed : vec2(0.0, 1.0);
		float d = length(vec2(dot(from, vec2(-along.y, along.x)), dot(from, along) / stretch));
		float inside = here * smoothstep(size, size * 0.55, d);
		// A drop is a little lens: what is seen through it is turned about and drawn in.
		bend -= from * inside * 1.5 / cells * vec2(1.0 / aspect, 1.0);
		glint += here * smoothstep(size * 0.5, size * 0.2, length(from + vec2(size * 0.35, size * 0.35))) * 0.07;
	}
	vec3 c = texture(screen, SCREEN_UV + bend).rgb;
	COLOR = vec4(c + glint, 1.0);
}
