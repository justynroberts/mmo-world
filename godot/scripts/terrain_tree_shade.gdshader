shader_type spatial;
render_mode cull_disabled, unshaded;
// What throws a tree's shadow (`TerrainTrees._flakes`): nothing to it but leaning with the tree in the wind.
#include "terrain_tree.gdshaderinc"

void vertex() {
	VERTEX += tree_lean(MODEL_MATRIX, VERTEX);
}

void fragment() {
	ALBEDO = vec3(0.0);
}
