shader_type spatial;
render_mode cull_back, specular_disabled, shadows_disabled;
// The leaves of the trees far off: as the near ones, but no shadow is looked up for them.
#include "terrain_tree_leaves.gdshaderinc"
