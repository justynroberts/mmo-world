shader_type sky;
// The sky by how high the sun is: deep blue over a pale horizon by day, and near sunset gold round the sun,
// rose opposite it, with thin high cloud lit from below. Still, so its light on the ground is worked out only
// when the hour changes.

#include "res://scripts/terrain_air.gdshaderinc"

void sky() {
	vec3 c = sky_toward(EYEDIR);
	// The sun itself, not in the light it throws on the ground: the sun lamp is that.
	if (!AT_CUBEMAP_PASS) {
		c += sky_warm() * smoothstep(0.99990, 0.99996, dot(EYEDIR, normalize(toward))) * 40.0 * step(-0.02, height) * light;
	}
	COLOR = c;
}
