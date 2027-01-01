shader_type spatial;
// The country far off: its shape and its colours, and nothing a walker would only see close to. The ground near
// the player is the real thing, drawn by terrain_pbr; this is cut away under it.
// Its haze is its own (the engine's is whole at a few kilometres, and a range across a lake was one flat tone
// with nothing of its slopes): the same haze worked out here, of the same colour, but never quite all of it.
render_mode cull_back;

global uniform float snow_line; // how high the ground must be for snow to lie: it comes down in a cold snap
uniform vec3 centre = vec3(0.0);   // the player
uniform float hole = 150.0;        // nothing of this is drawn nearer than that: the real ground is there
uniform float sea = 48.0;
uniform sampler2D mottle : repeat_enable, filter_linear_mipmap;
#include "terrain_land.gdshaderinc"

uniform vec3 haze_colour = vec3(0.6, 0.7, 0.8);
uniform float haze_density = 0.001;
uniform float haze_scatter = 0.25;   // how much it brightens toward the sun
uniform vec3 haze_sun = vec3(1.0);   // the sun's light
uniform float haze_sky = 0.0;        // how much of the sky behind it the haze takes
uniform float sky_shown = 1.0;
uniform float haze_most = 0.78;      // the most of anything the haze hides

#include "terrain_cloud.gdshaderinc"
#include "terrain_air.gdshaderinc"
varying float under_cloud;
varying vec3 world_pos;
varying float away;
varying float wet;
varying float wooded;
varying vec3 lie;
varying vec2 steep_here;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	away = distance(world_pos.xz, centre.xz);
	under_cloud = cloud_lit(world_pos.xz);
	wet = UV.x;
	wooded = UV.y;
	lie = NORMAL;
	steep_here = UV2;
	// Sunk a little where it meets the real ground, so its coarser shape never stands up through it.
	// A lake's surface too, under the near water: lying in the same place the near water took itself for the
	// shallows there and went clear, in a pale band along its far edge.
	VERTEX.y -= mix(mix(2.5, 0.0, smoothstep(hole, hole * 4.0, away)), 10.0 * (1.0 - smoothstep(hole * 1.35, hole * 1.9, away)), step(0.5, wet));
}

void fragment() {
	if (away < hole) {
		discard;
	}
	float big = texture(mottle, world_pos.xz / 420.0).r;
	float small = texture(mottle, world_pos.xz / 57.0).r;
	float patch = clamp((big * 0.6 + small * 0.4 - 0.5) * 2.4 + 0.5, 0.0, 1.0);
	vec3 grass = mix(vec3(0.045, 0.085, 0.012), vec3(0.135, 0.14, 0.03), patch);
	// The moor is heath: brown and purple, not a green field.
	float heath = smoothstep(0.3, 0.62, moor_at(world_pos.xz) + (small - 0.5) * 0.5);
	grass = mix(grass, mix(vec3(0.052, 0.04, 0.024), vec3(0.075, 0.036, 0.06), patch), heath * 0.9);
	vec3 rock = mix(vec3(0.085, 0.078, 0.07), vec3(0.16, 0.148, 0.132), small); // (half again as bright, bare slopes were snow patches on a green hill)
	vec3 sand = mix(vec3(0.27, 0.225, 0.15), vec3(0.37, 0.32, 0.22), patch) * mix(0.8, 1.1, small); // (brighter, a bank out in a lake was a white slab through the haze)
	vec3 soil = vec3(0.13, 0.09, 0.05);
	vec4 w = COLOR / max(COLOR.r + COLOR.g + COLOR.b + COLOR.a, 0.001);
	vec3 colour = grass * w.r + soil * w.g + rock * w.b + sand * w.a;
	// A face too steep to hold anything is rock, whatever lies at its top and its foot: these squares are wider
	// than a sea cliff, and one drawn from the turf above to the sand below was a pale ramp.
	// (By how steep the ground is at its corners and round them, which runs smoothly across a square and takes
	// in a cliff's very edge: by each triangle's own lie, a cliff was a row of facets, every one a different grey.)
	float rough = (small - 0.5) * 0.5 + (texture(mottle, world_pos.xz / 9.0).r - 0.5) * 0.4;
	float crag = max(smoothstep(0.8, 1.4, steep_here.x + rough), smoothstep(1.15, 1.7, steep_here.y + rough)) * smoothstep(sea + 0.3, sea + 1.6, world_pos.y);
	// The same rock as the cliff near at hand: brown, in beds that rise and fall, streaked down its face.
	float beds = texture(mottle, vec2((world_pos.x + world_pos.z) / 310.0, world_pos.y / 26.0 + big * 0.7)).r;
	float streak = texture(mottle, vec2((world_pos.x - world_pos.z) / 19.0, world_pos.y / 140.0)).r;
	vec3 face = mix(vec3(0.062, 0.043, 0.031), vec3(0.19, 0.135, 0.092), clamp(beds * 0.75 + streak * 0.45 - 0.1, 0.0, 1.0));
	colour = mix(colour, face, crag);
	// And it stands as a wall and is lit as one: with the slope its corners make of it, a cliff in shade near to
	// was a pale sunlit bank from further off.
	vec3 steep = normalize(vec3(lie.x, lie.y * 0.2, lie.z));
	NORMAL = normalize(mix(NORMAL, (VIEW_MATRIX * vec4(steep, 0.0)).xyz, crag));
	// Woods, from far off: darker, and broken into crowns.
	float crowns = texture(mottle, world_pos.xz / 23.0).r;
	float wood = smoothstep(0.25, 0.6, wooded + (crowns - 0.5) * 0.5) * w.r * (1.0 - crag);
	colour = mix(colour, mix(vec3(0.022, 0.05, 0.016), vec3(0.05, 0.085, 0.02), crowns), wood * 0.9);
	// The highest ground is bare and pale.
	colour = mix(colour, vec3(0.30, 0.29, 0.27), smoothstep(sea + 250.0, sea + 330.0, world_pos.y + (small - 0.5) * 40.0) * 0.7);
	// Under the sea the bed darkens with depth.
	colour = mix(colour, vec3(0.05, 0.12, 0.13), smoothstep(sea, sea - 14.0, world_pos.y));
	// Lakes and rivers, as they look from far off: dark, and bright where they catch the sky.
	float water = smoothstep(0.35, 0.6, wet);
	// Looked down on, water is dark; only at a glancing angle is it the sky, as the water near at hand is.
	// Where it takes over from the near water it is as dark as that is, and pales with distance from there.
	float glance = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0) * smoothstep(hole * 1.2, hole * 6.0, away);
	// By the water the ground is wet and dark: a sandbank out in a lake was a pale slab lying on it.
	colour *= mix(1.0, 0.5, smoothstep(0.02, 0.3, wet));
	// Snow on the heights, as the near ground has it.
	float lying = smoothstep(snow_line - 14.0, snow_line + 14.0, world_pos.y + sin(world_pos.x * 0.031) * 7.0 + sin(world_pos.z * 0.043) * 7.0) * smoothstep(0.62, 0.82, normalize(lie).y);
	colour = mix(colour, vec3(0.60, 0.63, 0.69), lying);
	ALBEDO = mix(colour, vec3(0.008, 0.028, 0.045), water) * under_cloud;
	ROUGHNESS = mix(0.95, mix(0.5, 0.08, glance), water);
	SPECULAR = mix(0.1, mix(0.0, 0.8, glance), water);
	METALLIC = water * 0.35 * glance;
	vec3 way = normalize(world_pos - CAMERA_POSITION_WORLD);
	vec3 fc = haze_colour + haze_sun * (pow(max(dot(way, normalize(toward)), 0.0), 8.0) * haze_scatter);
	// Under a deck of cloud far land goes into it: a range stood pale and whole against a storm's dark sky.
	float behind = max(haze_sky * 0.6, overcast * 0.92);
	if (behind > 0.001) {
		fc = mix(fc, sky_toward(normalize(vec3(way.x, max(way.y, 0.0) + 0.03, way.z))) * sky_shown, behind);
	}
	FOG = vec4(fc, min(1.0 - exp(-length(VERTEX) * haze_density), haze_most));
}
