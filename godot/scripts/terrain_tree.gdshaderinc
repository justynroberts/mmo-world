// What a tree's bark and its leaves share: the wind bends both alike.
uniform vec2 wind = vec2(0.8, 0.6);
#include "terrain_cloud.gdshaderinc"
varying float under_cloud;
global uniform float weather_wind; // how hard it blows, 0 to 1: a breeze is 0.3

vec3 tree_lean(mat4 model, vec3 at) {
	// The whole tree leans with the gusts, more the higher up, and springs back.
	vec3 foot = model[3].xyz;
	float along = dot(foot.xz, wind);
	float gust = 0.45 + 0.35 * sin(TIME * 0.7 - along * 0.11 + foot.z * 0.05) + 0.2 * sin(TIME * 1.3 - along * 0.23 + foot.x * 0.17);
	float up = max(at.y, 0.0);
	float lean = up * up * 0.0011 * (0.25 + weather_wind * 2.6) * gust;
	// A tree is only turned about its trunk and sized, and the wind blows level, so the way back into the tree's
	// own space is its matrix the other way round over its width squared: no inverse to work out for every vertex.
	return (vec3(wind.x, 0.0, wind.y) * mat3(model)) * lean * length(model[1].xyz) / dot(model[0].xyz, model[0].xyz);
}
