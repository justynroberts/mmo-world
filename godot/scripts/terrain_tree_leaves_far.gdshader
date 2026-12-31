shader_type spatial;
render_mode cull_disabled, specular_disabled, shadows_disabled;
// The leaves of the trees far off: as the near ones, but no shadow is looked up for them.
// (Two-sided, as those are: one-sided, a fir's hanging boughs were gone from below and it stood on a cliff top
// as a bare pole.)
#include "terrain_tree_leaves.gdshaderinc"
