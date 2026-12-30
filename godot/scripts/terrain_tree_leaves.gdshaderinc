#include "terrain_tree.gdshaderinc"
// A tree's leaves: sprays of them cut from photographs, lit as one soft crown, stirred by the wind, with the sun
// through them from behind. The plain trees far off are drawn with this too, their trunks a flat bark colour.

uniform sampler2D cards : source_color, repeat_disable, filter_linear_mipmap_anisotropic;
uniform vec3 tint = vec3(1.0);
uniform vec3 bark = vec3(0.16, 0.12, 0.09);
uniform vec3 through : source_color = vec3(0.42, 0.50, 0.10);
uniform float flutter = 0.05;
uniform float richer = 1.45; // how much greener than its scan, which was of leaves laid flat under a lamp
global uniform float weather_wet;
varying float leaf;
varying float shade;
varying vec3 hue;
varying float far_off;

void vertex() {
	leaf = COLOR.a;
	shade = COLOR.b;
	under_cloud = cloud_lit(MODEL_MATRIX[3].xz);
	// Each tree a little its own green.
	hue = mix(vec3(0.82, 0.92, 0.80), vec3(1.12, 1.06, 0.82), INSTANCE_CUSTOM.r) * mix(0.8, 1.1, INSTANCE_CUSTOM.g);
	// And its kind: the lighter, yellower green, or the darker and bluer (`TerrainTrees._draw` says which).
	hue *= mix(vec3(1.0), vec3(0.60, 0.80, 0.78), INSTANCE_CUSTOM.b);
	vec3 foot = MODEL_MATRIX[3].xyz;
	float blowing = 0.3 + weather_wind * 2.2;
	float beat = TIME * (2.1 + COLOR.g * 1.7) + COLOR.g * 40.0 + foot.x * 0.7;
	vec3 stir = (NORMAL * sin(beat) + vec3(0.0, 0.6, 0.0) * sin(beat * 0.63 + 1.7)) * COLOR.r * flutter * blowing;
	VERTEX += tree_lean(MODEL_MATRIX, VERTEX) + stir * leaf;
	far_off = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
}

void fragment() {
	vec4 c = texture(cards, UV);
	// Far off the picture is small and its gaps blur into it: cut less away, or crowns thin to nothing.
	float cut = mix(0.42, 0.14, smoothstep(12.0, 90.0, far_off));
	if (leaf < 0.5) {
		ALBEDO = bark * under_cloud;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		AO = 0.5;
	} else {
		if (c.a < cut) {
			discard;
		}
		// A spray is given the crown's own roundness to be lit by (`TerrainTrees._card`), whichever side of it
		// is seen: the engine turns a picture's back to face the eye, which lit half of every crown as if it
		// were the far side, and the whole tree came out one even green.
		if (!FRONT_FACING) {
			NORMAL = -NORMAL;
		}
		// Darker in the heart of the crown, where less light gets.
		// The scans are of leaves laid flat under a lamp: greener than that on the tree.
		vec3 green = mix(vec3(dot(c.rgb, vec3(0.3333))), c.rgb, richer);
		ALBEDO = green * tint * hue * mix(0.3, 1.0, shade) * mix(1.0, 0.8, weather_wet) * under_cloud;
		ROUGHNESS = mix(0.8, 0.4, weather_wet);
		SPECULAR = mix(0.03, 0.25, weather_wet); // dry leaves seen edge on do not mirror the sky
		// Less of the sky gets into the heart of a crown, or under it, and less of the sun.
		float skyward = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y;
		AO = mix(0.25, 0.85, shade) * mix(0.4, 1.0, smoothstep(-0.5, 0.6, skyward));
		AO_LIGHT_AFFECT = 0.4;
	}
}

void light() {
	// Leaves are lit from in front and glow with the light that comes through them from behind; and a leaf in
	// the shade of others still has the green light that has come down through those.
	float facing = dot(NORMAL, LIGHT);
	float open = mix(mix(0.25, 0.75, shade), 1.0, ATTENUATION);
	vec3 came_through = through * (0.35 + 0.65 * max(-facing, 0.0)) * open * leaf;
	// The plain trunks of trees far off take no shadows: they are lit as if under their own leaves.
	DIFFUSE_LIGHT += LIGHT_COLOR * (max(facing, 0.0) * ATTENUATION * mix(0.3, 1.0, leaf) + came_through) / PI;
}
