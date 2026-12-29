// Where the crowns of trees stand over the ground round the player (`terrain_demo.gd` `_tend_canopy`): a map
// seen from above, a unit of ground to a dot, 1 under the thick of a crown and 0 in the open.
global uniform sampler2D canopy_map : repeat_disable, filter_linear;
global uniform vec3 canopy_at; // the map's corner (x, z) and how many units it covers each way: none if 0

float canopy(vec2 xz) {
	if (canopy_at.z < 1.0) {
		return 0.0;
	}
	vec2 uv = (xz - canopy_at.xy) / canopy_at.z;
	// It ends in open ground, not at a line.
	vec2 edge = smoothstep(vec2(0.0), vec2(0.08), uv) * smoothstep(vec2(0.0), vec2(0.08), 1.0 - uv);
	return textureLod(canopy_map, uv, 0.0).r * edge.x * edge.y;
}

// And where stones lie on it near the player (`_tend_stones`): a finer map, 1 under a stone and fading out round
// it, for the shade a stone keeps at its foot.
global uniform sampler2D stone_map : repeat_disable, filter_linear;
global uniform vec3 stone_at; // its corner (x, z) and how many units it covers each way: none if 0

float by_stone(vec2 xz) {
	if (stone_at.z < 1.0) {
		return 0.0;
	}
	vec2 uv = (xz - stone_at.xy) / stone_at.z;
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		return 0.0;
	}
	return textureLod(stone_map, uv, 0.0).r;
}
