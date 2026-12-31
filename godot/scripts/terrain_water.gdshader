shader_type spatial;
render_mode cull_disabled, specular_schlick_ggx, ambient_light_disabled;
#include "res://scripts/terrain_air.gdshaderinc"
// Still water: clear at the edge, taking up the light the deeper it is, with small wind ripples on it that
// catch the sky and draw the sun out into a path. One level across the whole map.

uniform vec3 deep : source_color = vec3(0.03, 0.07, 0.065);
uniform vec3 murk = vec3(1.5, 0.75, 0.9); // how fast each colour is lost with depth
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest;
uniform sampler2D behind : hint_screen_texture, filter_linear, repeat_disable;

uniform sampler2D flow : filter_linear, repeat_disable; // which way the water goes (red, green), over the whole ground
uniform float across = 256.0;
uniform float sky_shown = 1.0; // how bright the sky is drawn, against how bright it is worked out
uniform float rough = 0.3; // how rough it is: glass at 0, a fair day's ripple at 0.3, a storm's sea past 1
uniform float gives_way = 0.0; // how far off the far country's water takes over (0: there is none)
instance uniform float runs = 0.0; // 1 for a river: which way it goes is in its own vertices (UV), not the map
varying vec2 own_way;
uniform sampler2D ripples : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

#include "res://scripts/terrain_rain.gdshaderinc"

varying vec3 world_pos;

// Ripples carried along the flow: two copies, each fading out before it is drawn out too far.
vec2 carried(vec2 p, vec2 way) {
	float a = fract(TIME * 0.16);
	float b = fract(TIME * 0.16 + 0.5);
	vec2 m = texture(ripples, (p - way * a * 2.4) * 0.21).rg - 0.5 + (texture(ripples, (p - way * a * 3.2) * 0.63).rg - 0.5) * 0.7;
	vec2 n = texture(ripples, (p - way * b * 2.4) * 0.21 + 0.37).rg - 0.5 + (texture(ripples, (p - way * b * 3.2) * 0.63 + 0.61).rg - 0.5) * 0.7;
	return mix(m, n, abs(a * 2.0 - 1.0));
}

// The lean of the surface: waves of many lengths, each going its own way.
vec2 lean(vec2 p, float away) {
	vec2 sum = vec2(0.0);
	// Wind makes waves higher and, blowing hard, longer too.
	float heavy = smoothstep(0.45, 1.2, rough);
	float amp = 0.012 * (0.22 + rough * 2.6);
	float len = mix(1.6, 0.8, heavy);
	float turn = 0.6;
	for (int i = 0; i < 4; i++) {
		vec2 way = vec2(cos(turn), sin(turn));
		float at = dot(p, way) * len + TIME * sqrt(len * 3.2) + float(i) * 1.7;
		// Waves finer than can be seen from here are left out, not left to sparkle.
		float seen = 1.0 - smoothstep(30.0, 90.0, away * len * 0.25);
		sum += way * cos(at + sin(dot(p, way.yx) * len * 0.37 + float(i)) * 1.3) * amp * seen;
		len *= 1.47;
		amp *= 0.93;
		turn += 2.1;
	}
	return sum;
}

// What the water mirrors: the hills and grass on the screen where the ray meets them, or else the sky.
// The bounce light's own reflections are far too coarse for a mirror.
vec3 mirrored(vec3 from, vec3 way, vec3 world_way, mat4 proj, mat4 inv) {
	vec3 sky = sky_toward(normalize(vec3(world_way.x, abs(world_way.y) + 0.01, world_way.z))) * sky_shown;
	float step_by = 0.35;
	vec3 p = from;
	for (int i = 0; i < 26; i++) {
		p += way * step_by;
		step_by *= 1.17;
		vec4 q = proj * vec4(p, 1.0);
		if (q.w <= 0.0) {
			break;
		}
		vec2 uv = q.xy / q.w * 0.5 + 0.5;
		if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
			break;
		}
		float raw = textureLod(depth_texture, uv, 0.0).r;
		if (raw <= 0.00001) {
			continue; // the sky
		}
		vec4 v = inv * vec4(uv * 2.0 - 1.0, raw, 1.0);
		float behind_by = v.z / v.w - p.z;
		if (behind_by > 0.0 && behind_by < step_by * 2.5 + 0.5) {
			vec2 rim = smoothstep(vec2(0.0), vec2(0.08), uv) * smoothstep(vec2(0.0), vec2(0.08), 1.0 - uv);
			return mix(sky, textureLod(behind, uv, 0.0).rgb, rim.x * rim.y);
		}
	}
	return sky;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	own_way = UV;
}

void fragment() {
	bool above = CAMERA_POSITION_WORLD.y > world_pos.y;
	float away = distance(world_pos, CAMERA_POSITION_WORLD);
	vec2 way = mix(textureLod(flow, world_pos.xz / across, 0.0).rg, own_way, runs);
	vec2 slope = lean(world_pos.xz, away) + carried(world_pos.xz, way) * vec2(0.17, -0.17) * (0.4 + length(way)) * (0.45 + rough * 1.85);
	float calm = 0.55 + 0.45 * sin(world_pos.x * 0.13 + 2.0) * sin(world_pos.z * 0.17); // gusts lie on it in patches
	slope *= mix(calm, 1.0, smoothstep(0.45, 1.2, rough)); // (in a gale there are no calm patches)
	if (weather_rain > 0.01 && away < 70.0) {
		slope += rain_rings(world_pos.xz * 0.8) * 0.16 * (1.0 - smoothstep(40.0, 70.0, away));
	}
	vec3 n = normalize(vec3(-slope.x, 1.0, -slope.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz) * (above ? 1.0 : -1.0);
	// How much water is looked through to what is under it.
	vec2 bent = SCREEN_UV + slope * 0.25 / max(-VERTEX.z * 0.15, 1.0);
	vec4 v = INV_PROJECTION_MATRIX * vec4(bent * 2.0 - 1.0, texture(depth_texture, bent).r, 1.0);
	float through = VERTEX.z - v.z / v.w;
	if (through < 0.0) {
		bent = SCREEN_UV;
		v = INV_PROJECTION_MATRIX * vec4(bent * 2.0 - 1.0, texture(depth_texture, bent).r, 1.0);
		through = max(VERTEX.z - v.z / v.w, 0.0);
	}
	vec3 kept = exp(-murk * through * 0.75);
	float fresnel = 0.02 + 0.98 * pow(1.0 - clamp(dot(normalize(VIEW), NORMAL), 0.0, 1.0), 5.0);
	if (!above) {
		kept = vec3(0.7, 0.85, 0.8);
	}
	ALBEDO = deep * (1.0 - kept.g);
	EMISSION = textureLod(behind, bent, 0.0).rgb * kept * (1.0 - fresnel);
	if (above) {
		vec3 back = reflect(-normalize(VIEW), NORMAL);
		EMISSION += mirrored(VERTEX, back, (INV_VIEW_MATRIX * vec4(back, 0.0)).xyz, PROJECTION_MATRIX, INV_PROJECTION_MATRIX) * fresnel;
	}
	ROUGHNESS = mix(0.04, 0.16, smoothstep(10.0, 80.0, away));
	SPECULAR = 0.5;
	// Where it laps the shore: a thin, broken line of froth that comes a little way up and goes back.
	// The water's edge is not the ground's: left to where the flat sheet meets the ground it ran in straight
	// pieces with corners, facet by facet of the ground. It wanders in and out by a hand's breadth, with the lap
	// of the water, and thins away over more of its depth.
	float lap = 0.5 + 0.5 * sin(TIME * 0.8 + world_pos.x * 0.31 + world_pos.z * 0.23);
	float wander = sin(world_pos.x * 1.9 + sin(world_pos.z * 1.3) * 2.0) * sin(world_pos.z * 2.3 + sin(world_pos.x * 0.9) * 2.0) * 0.5
		+ sin(world_pos.x * 5.3 + world_pos.z * 4.1) * sin(world_pos.z * 6.7 - world_pos.x * 3.1) * 0.25;
	float edge = above ? max(through - 0.07 - wander * 0.09 - lap * 0.05, 0.0) : through;
	if (above && edge < 0.4) {
		float broken = 0.5 + 0.5 * sin(world_pos.x * 7.3 + sin(world_pos.z * 5.1 + TIME * 0.6) * 1.7) * sin(world_pos.z * 6.1 - world_pos.x * 2.3);
		float froth = smoothstep(0.0, 0.05, edge) * (1.0 - smoothstep(0.06, 0.12 + 0.14 * lap, edge)) * mix(0.25, 1.0, broken) * 0.45;
		ALBEDO = mix(ALBEDO, vec3(0.82, 0.84, 0.82), froth);
		EMISSION *= 1.0 - froth;
		ROUGHNESS = mix(ROUGHNESS, 0.7, froth);
	}
	// No hard line where it meets the shore.
	ALPHA = smoothstep(0.0, 0.3, edge);
	// Nor where it gives way to the far country's water: its last few metres thin out in a ring round the eye,
	// or the edge is wherever the squares of ground held happen to end, in steps across a lake.
	if (gives_way > 0.0) {
		ALPHA *= 1.0 - smoothstep(gives_way, gives_way + 16.0, distance(world_pos.xz, CAMERA_POSITION_WORLD.xz));
	}
}
