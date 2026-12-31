shader_type canvas_item;
// The country's own map behind the first screen: faint, a little greyed, and feathered away to nothing towards
// the edges of the screen, so what is written at the sides is on the dark.
uniform float shown = 0.0;   // 0 to 1 as it comes in
uniform float most = 0.5;    // how much of it is seen at its strongest
uniform vec2 cover = vec2(1.0); // how much of the picture, each way, fills the screen (it is not squashed)

void fragment() {
	vec3 c = texture(TEXTURE, (UV - 0.5) * cover + 0.5).rgb;
	c = mix(vec3(dot(c, vec3(0.3, 0.59, 0.11))), c, 0.75) * 0.9;
	vec2 from = abs(UV - 0.5) * 2.0;
	float feather = (1.0 - smoothstep(0.18, 0.95, from.x)) * (1.0 - smoothstep(0.35, 1.0, from.y));
	COLOR = vec4(c, feather * most * shown);
}
