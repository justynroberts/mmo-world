// The level of the country's water round the player (`terrain_demo.gd` `_tend_shore`): a map seen from above of
// how high the water stands over each spot, and beside it, with far below the ground where there is none near.
global uniform sampler2D shore_map : repeat_disable, filter_linear;
global uniform vec4 shore_at; // the map's corner (x, z), how many units it covers each way, and 1 if there is one

float shore_level(vec2 xz) {
	if (shore_at.w < 0.5) {
		return -1.0e4;
	}
	vec2 uv = (xz - shore_at.xy) / shore_at.z;
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		return -1.0e4;
	}
	return textureLod(shore_map, uv, 0.0).r;
}
