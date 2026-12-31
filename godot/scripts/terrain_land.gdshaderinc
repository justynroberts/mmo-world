// The whole country's kinds of ground from above (`TerrainWorld.land_map`, set by `terrain_demo.gd`): how much
// of somewhere is moor, where heath grows and not grass.
global uniform sampler2D land_map : repeat_disable, filter_linear;
global uniform float land_size; // how far across the country is: 0 if there is none

float moor_at(vec2 xz) {
	if (land_size < 1.0) {
		return 0.0;
	}
	return textureLod(land_map, xz / land_size, 0.0).r;
}
