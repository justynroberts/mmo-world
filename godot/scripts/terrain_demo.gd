extends Node3D
## A patch of smooth ground to walk on, dig in and throw rocks about, with no server unless asked for one: the terrain
## crate through the extension, a first-person body, boulders, grass, sound that knows where it is,
## and the light the realistic look will be judged by.
##
##   scripts/build_godot.sh release
##   godot --path godot res://terrain_demo.tscn
##   godot --headless --path godot --script res://tools/check_terrain.gd     (checks it, nobody at the keys)
##
## With others, in a world a server keeps (docs/voxel/STATUS.md, "Together"):
##   target/release/voxel-server
##   godot --path godot res://terrain_demo.tscn -- --join 127.0.0.1
##
## Click to take the mouse, Esc to let it go.
## Walking works without it.
##   W A S D   walk          Shift  run          Space  jump, and held at a ledge, climb it
##   Ctrl      crouch        V      first or third person
##   Left      dig           Right  fill         Middle smooth       Q  flatten
##   1-4       material (grass, soil, rock, sand)                    [ ]  brush size
##   B         throw a boulder                   L      lamp
##   , .       earlier and later in the day      G      bounce light (SDFGI)      F  fog
##   X         eyes adapt to the light           N      camera bob and dip        M  sound      F1  help
##   C         the cinematic finish on the picture
##   R         automatic resolution, which holds the frame rate (on to begin with)

const ACROSS := 16        # chunks along each side of the ground: 16 units each at 0.5 unit voxels, 256 units
const UP_CHUNKS := 4      # chunks high: 64 units
const SEED := 7
const MESH_MS := 6.0      # how long a frame may spend meshing

# The body's own measures: as in crates/terrain/src/body.rs, which moves it.
const RADIUS := 0.35
const STAND := 1.8
const CROUCH := 1.0
const EYE_BELOW_TOP := 0.15
const WALK := 1.5
const RUN := 6.0
const GRAVITY := 9.8
const REACH := 6.0

# Boulders.
const BOULDERS_MOST := 48
const BOUNCE := 0.22      # how much of the speed into the ground comes back out
const ROLL_LOSS := 0.5    # share of speed lost a second while touching ground
const ROLL_GRIP := 0.3    # and what the ground takes off it besides, as a share of its weight: it stops on slopes gentler than 17 degrees
const THROW := 9.0

# Grass.
const GRASS_NEAR := 50.0  # chunks whose middle is nearer than this have grass
const GRASS_FAR := 62.0   # and further than this, lose it
const GRASS_FULL := 9.0  # every tuft is drawn nearer than this, thinning to GRASS_THIN of them at GRASS_FAR
const GRASS_THIN := 0.22
const GRASS_FINE := 9.0  # chunks nearer than this have the finest blades
const GRASS_PLAIN := 21.0 # and further than this, the plainest
# Plants and rocks: scanned models, many of each drawn at once. For each set: the models of it to use ("" for all),
# what ground it wants (0 grass, 1 bare earth and stones, 2 either), how many to a triangle of ground where it grows
# at all, how much of the land that is, its size from and to, how deep it sits (of its size), how far off it is
# seen, whether it throws a shadow, the most triangles one may have, and whether it is in the way.
const PLANTS := [
	["shrub_sorrel_01", "_a,_b,_c,_e,_f", 0, 0.07, 0.40, 2.6, 4.4, 0.0, 17.0, false, 300, false],
	["dandelion_01", "", 0, 0.026, 0.40, 1.6, 2.6, 0.0, 24.0, false, 1500, false],
	["fern_02", "_a,_d", 0, 0.028, 0.26, 1.3, 2.6, 0.02, 48.0, false, 900, false],
	["wild_rooibos_bush", "_a,_b,_c", 0, 0.0045, 0.34, 1.6, 3.0, 0.03, 100.0, true, 1000, false],
	["rock_moss_set_02", "", 2, 0.0016, 0.55, 0.25, 0.7, 0.12, 80.0, true, 700, true],
	["rock_moss_set_01", "", 2, 0.0005, 0.50, 0.6, 1.5, 0.10, 190.0, true, 1300, true],
]
const PLANTS_FAR := 200.0 # chunks nearer than this have what plants and rocks they have
const MODELS := "res://models/nature/"
const FLOW_ACROSS := 96   # points along each side of the flow map

const JOBS_MOST := 3      # worker threads kept busy at once with grass and coarser ground
const COARSE_AFTER := 0.6 # seconds a chunk goes unchanged before its coarser versions are made

# Water.
const POND_SPOKES := 48

# Slumping.
const SETTLE_EVERY := 3   # physics ticks between rounds of slumping at a site
const SETTLE_ROUNDS := 3

const MATERIALS := ["grass", "soil", "rock", "sand"]
const STEP_SOUND := ["grass", "road", "stone", "road"] # which recorded footsteps each material uses

var terrain                       # TerrainWorld, from the extension
const TEXTURES := "res://textures/terrain/"
var material: ShaderMaterial
var textured := false
var meshes := {}                  # chunk (Vector3i) -> MeshInstance3D
var queue: Array[Vector3i] = []   # chunks waiting to be meshed
var queued := {}
var total_triangles := 0

var grass := {}                   # chunk (Vector3i) -> MultiMeshInstance3D
var grass_material: ShaderMaterial
var tufts: Array[ArrayMesh] = []  # near, middling and far: the same blades, more simply made
var grass_wait := 0.0
var jobs: Array[Dictionary] = []  # work on other threads: {id, kind, chunk, stamp, out}
var stamps := {}                  # chunk -> how many times it has been meshed, so work on an old mesh is dropped
var coarse_due := {}              # chunk -> when (ms) to make its coarser versions
var growing := {}                 # chunk -> true while its grass is being worked out

var plant_kinds: Array = []       # for each of PLANTS, its meshes
var plants := {}                  # chunk -> the nodes that hold its plants and rocks
var plants_old := {}              # chunks whose ground has changed since
var planting := {}
var plant_wait := 0.0
var stones_at := {}               # chunk -> [Vector4(where, how wide)] for the rocks that are in the way
var rays: MeshInstance3D          # light streaming past what stands before the sun
var motes: GPUParticles3D         # pollen and dust on the air
var finish: ColorRect             # the finish on the picture
var glare := 0.0                  # how much the low sun makes of them: most near either end of the day

var governed := true              # resolution follows the frame rate
var gov_scale := 1.0
var gov_t := 0.0
var gov_n := 0
var gov_wait := 0.0               # seconds of running well still wanted before a step up
var gov_cap := 1.0                # no higher than this until gov_cap_for runs out
var gov_cap_for := 0.0
var blades := 0

var pos := Vector3.ZERO
var vel := Vector3.ZERO
var yaw := -PI / 2.0
var pitch := 0.0
var on_ground := false
var crouching := false
var third_person := false
var brush := 1.5
var fill_with := 1
var act_wait := 0.0
var always_active := false       # keys count without the mouse taken: for tools/check_terrain.gd

var climbing := false
var climb_from := Vector3.ZERO
var climb_to := Vector3.ZERO
var climb_t := 0.0
var climbs := 0

var camera_motion := true
var bob := 0.0
var dip := 0.0
var dip_vel := 0.0
var fall_speed := 0.0            # how fast the last landing was

var boulders: Array = []          # each {pos, vel, r, node, still}
var rock_material: StandardMaterial3D
var stones: Array[ArrayMesh] = [] # a few shapes of boulder, a unit across the middle

var water_y := 0.0                # the pond's level
var pond_at := Vector3.ZERO       # the middle of the pond, at its surface
var pond_shore := PackedFloat32Array() # how far out the shore is along each spoke from the middle
var water: MeshInstance3D
var water_material: ShaderMaterial
const EVENING := "res://textures/sky/evening.hdr" # a photographed sky, whose light is the evening's
var photo_sky := false
var swimming := false
var underwater := false           # the camera, not the body
var muffle := -1                  # which effect on the World bus dulls sound under water
var splash_sound: AudioStream
var wet_steps: Array = []

var settling: Array = []          # places where ground is still slumping, each {at, r, wait, calls}
var slumps := 0                   # how many rounds of slumping have moved ground

var day := 0.722                   # 0 midnight, 0.25 sunrise, 0.5 noon, 0.75 sunset
var sun: DirectionalLight3D
var sky_air: ShaderMaterial
var mist: ShaderMaterial          # what lies in the low ground
var haze := Color.WHITE           # the colour distance fades to
var camera: Camera3D
var eyes: CameraAttributesPractical
var body: MeshInstance3D
var lamp: OmniLight3D
var env: Environment
var help: Label

var online := false               # in a world a voxel-server keeps, and not one of our own
var net := {}                     # what the last step of it said (`TerrainWorld.net_step`)
var people := {}                  # everybody else in it: number -> Node3D
var held_keys := -1               # keys held whatever the keyboard says, for scripts: see _keys
var notice: Label

var sound_on := true
var reverb: AudioEffectReverb
var steps := {}                   # "grass" -> [AudioStream, ...]
var voices: Array[AudioStreamPlayer] = []
var next_voice := 0
var wind: AudioStreamPlayer
var birds: AudioStreamPlayer
var dig_sound: AudioStream
var fill_sound: AudioStream
var stride := 0.0
var steps_taken := 0
var last_step := ""
var shut := 0.0                   # how shut in the listener is, 0 open air to 1 deep in a cave
var listen_wait := 0.0

func _ready() -> void:
	if not ClassDB.class_exists("TerrainWorld"):
		push_error("TerrainWorld is missing: build the extension with scripts/build_godot.sh")
		get_tree().quit(1)
		return
	_draw_at(1.0)
	get_viewport().mesh_lod_threshold = 2.0 # coarser ground and rocks a little sooner than the engine would
	terrain = ClassDB.instantiate("TerrainWorld")
	terrain.reset(0.5)
	var t0 := Time.get_ticks_msec()
	terrain.fill_demo(ACROSS, UP_CHUNKS, SEED)
	print("ground made in %d ms, %d chunks hold a surface" % [Time.get_ticks_msec() - t0, terrain.dense_chunks()])

	material = ShaderMaterial.new()
	# Photographed texture sets if the project has them, plain colours if not.
	textured = ResourceLoader.exists(TEXTURES + "grass_colour.jpg")
	if textured:
		material.shader = load("res://scripts/terrain_pbr.gdshader")
		for kind in ["grass", "soil", "rock", "sand", "stones"]:
			for map in ["colour", "normal", "orh"]:
				material.set_shader_parameter("%s_%s" % [kind, map], load("%s%s_%s.jpg" % [TEXTURES, kind, map]))
	else:
		material.shader = load("res://scripts/terrain_demo.gdshader")
	grass_material = ShaderMaterial.new()
	grass_material.shader = load("res://scripts/terrain_grass.gdshader")
	tufts = [_make_tuft(30, 3), _make_tuft(11, 2), _make_tuft(6, 1)]
	rock_material = StandardMaterial3D.new()
	rock_material.albedo_color = Color(0.36, 0.35, 0.33)
	rock_material.roughness = 0.9
	if textured:
		rock_material.albedo_color = Color(1.7, 1.7, 1.6)
		rock_material.albedo_texture = load(TEXTURES + "rock_colour.jpg")
		rock_material.normal_enabled = true
		rock_material.normal_texture = load(TEXTURES + "rock_normal.jpg")
		rock_material.uv1_triplanar = true
		rock_material.uv1_scale = Vector3.ONE * 0.45
	for i in 4:
		stones.append(_make_stone(i))
	_make_sky()
	_make_body()
	_make_help()
	_make_sound()
	_make_air()
	_make_plants()
	_set_day()
	_make_water()
	_make_flow()

	# Stand a little way from the cave's mouth, facing it.
	var size: float = ACROSS * terrain.chunk_size()
	var top: float = UP_CHUNKS * terrain.chunk_size()
	var start := Vector3(size * 0.5 - size * 0.2 - 9.0, top - 1.0, size * 0.5)
	var down: float = terrain.raycast(start, Vector3.DOWN, top)
	pos = Vector3(start.x, start.y - maxf(down, 0.0) + 0.2, start.z)

	# Every chunk with ground in it, and the ones just below and west and north of them, which carry
	# the surface along the faces they share.
	for c in terrain.chunks():
		for dx in [-1, 0]:
			for dy in [-1, 0]:
				for dz in [-1, 0]:
					_want(c + Vector3i(dx, dy, dz))
	_sort_queue()
	_join()

# ---- the sky and the light ----

func _make_sky() -> void:
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 150.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_split_1 = 0.16
	sun.directional_shadow_blend_splits = true
	RenderingServer.directional_shadow_atlas_set_size(3072, true)
	sun.light_angular_distance = 0.0 # edges that soften with distance cost 2 ms a frame
	sun.shadow_blur = 1.6
	add_child(sun)
	photo_sky = ResourceLoader.exists(EVENING)

	env = Environment.new()
	var sky := Sky.new()
	water_material = ShaderMaterial.new()
	water_material.shader = load("res://scripts/terrain_water.gdshader")
	sky_air = ShaderMaterial.new()
	sky_air.shader = load("res://scripts/terrain_sky.gdshader")
	sky.sky_material = sky_air
	if photo_sky:
		for sees_sky: ShaderMaterial in [sky_air, water_material]:
			sees_sky.set_shader_parameter("evening", load(EVENING))
			sees_sky.set_shader_parameter("photo_sun", Vector2(0.6035, 0.453))
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.set("tonemap_mode", 4) # AgX; 3 is ACES
	env.tonemap_white = 6.0
	env.set("tonemap_agx_contrast", 1.45)
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.2
	env.adjustment_color_correction = _grade()
	env.sdfgi_enabled = true
	env.sdfgi_use_occlusion = true
	env.sdfgi_min_cell_size = 0.8 # half this size meant twice the slow frames on the move
	env.sdfgi_energy = 0.6 # shade stays shade
	env.sdfgi_cascades = 3 # reaches about 200 units each way, most of this ground
	RenderingServer.gi_set_use_half_resolution(true) # bounce light is soft: half size costs a third and looks the same
	RenderingServer.environment_set_sdfgi_ray_count(RenderingServer.ENV_SDFGI_RAY_COUNT_8)
	RenderingServer.environment_set_volumetric_fog_volume_size(56, 56)
	RenderingServer.environment_set_ssao_quality(RenderingServer.ENV_SSAO_QUALITY_LOW, true, 0.5, 2, 50.0, 300.0)
	env.ssao_enabled = true
	env.ssil_enabled = false # the cheaper bounce light, for when SDFGI is off (G): both at once is paying twice
	# Two kinds of air: haze over distance, and mist in the hollows (`terrain_mist.gdshader`) that takes the sun's
	# light and the shadows across it.
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.0005
	env.volumetric_fog_anisotropy = 0.55
	env.volumetric_fog_length = 170.0
	env.volumetric_fog_detail_spread = 2.2
	env.volumetric_fog_ambient_inject = 0.12
	env.fog_sun_scatter = 0.25
	env.fog_aerial_perspective = 0.35
	env.fog_sky_affect = 0.0
	mist = ShaderMaterial.new()
	mist.shader = load("res://scripts/terrain_mist.gdshader")
	var low := FogVolume.new()
	low.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
	var across: float = ACROSS * terrain.chunk_size()
	low.size = Vector3(across * 1.5, 60.0, across * 1.5)
	low.position = Vector3(across * 0.5, 30.0, across * 0.5)
	low.material = mist
	add_child(low)
	# None of it in the cave: it is cold damp air that lies there, not lit mist.
	var dry := FogMaterial.new()
	dry.density = -1.0
	dry.edge_fade = 0.15
	var mid := across * 0.5
	var way := [Vector2(mid - across * 0.185, mid + 0.3), Vector2(mid - across * 0.08, mid + across * 0.03), Vector2(mid + across * 0.06, mid - across * 0.02), Vector2(mid + across * 0.185, mid + across * 0.036)]
	for k in 3:
		for t in [0.0, 0.25, 0.5, 0.75]:
			var at: Vector2 = way[k].lerp(way[k + 1], t)
			var hole := FogVolume.new()
			hole.shape = RenderingServer.FOG_VOLUME_SHAPE_ELLIPSOID
			var roof := _ground_at(at.x, at.y)
			hole.size = Vector3(19.0, 14.0, 15.0)
			hole.position = Vector3(at.x, roof - 7.5, at.y)
			hole.material = dry
			add_child(hole)
	env.glow_enabled = true
	env.glow_intensity = 0.55
	env.glow_bloom = 0.03
	env.glow_hdr_threshold = 1.1
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

func _set_day() -> void:
	day = fposmod(day, 1.0)
	var turn := (day - 0.25) * TAU             # 0 at sunrise, a quarter turn at noon
	var height := sin(turn)                    # 1 overhead, 0 on the horizon, below it at night
	sun.rotation = Vector3(-turn, deg_to_rad(-48.0), 0.0)
	sun.light_energy = clampf(height * 14.0, 0.0, 1.0) * 3.4
	sun.visible = sun.light_energy > 0.0
	var low := smoothstep(0.02, 0.6, height)
	sun.light_color = Color(1.0, 0.50, 0.20).lerp(Color(1.0, 0.95, 0.86), pow(low, 0.55))
	# The sky and the air take their colours from the same height.
	var light := clampf(height * 2.5 + 0.6, 0.03, 1.0)
	for sees_sky: ShaderMaterial in [sky_air, water_material]:
		sees_sky.set_shader_parameter("height", height)
		sees_sky.set_shader_parameter("light", light)
		sees_sky.set_shader_parameter("toward", sun.basis.z)
		sees_sky.set_shader_parameter("photo", smoothstep(0.0, 0.05, height) * (1.0 - smoothstep(0.34, 0.6, height)) if photo_sky else 0.0)
	glare = smoothstep(0.0, 0.06, height) * lerpf(1.0, 0.12, smoothstep(0.2, 0.7, height))
	for lit: ShaderMaterial in [rays.material_override, motes.material_override]:
		lit.set_shader_parameter("toward", sun.basis.z)
	haze = Color(0.78, 0.56, 0.42).lerp(Color(0.62, 0.72, 0.84), low) * light
	env.volumetric_fog_albedo = Color(0.95, 0.90, 0.86)
	# Mist gathers toward either end of the day and burns off by the middle of it.
	mist.set_shader_parameter("thickness", lerpf(0.013, 0.003, smoothstep(0.1, 0.7, height)))
	_air()

func _air() -> void:
	# Under water the world is close and green; out of it, far things go to the colour of the sky behind them.
	env.fog_enabled = underwater or env.volumetric_fog_enabled
	env.fog_light_color = Color(0.05, 0.16, 0.15) if underwater else haze
	env.fog_density = 0.14 if underwater else 0.0008

func _grade() -> GradientTexture1D:
	# What each tone becomes, dark to light: shadows leaned cool, lights warm, and a little more between them.
	var tones := Gradient.new()
	tones.offsets = PackedFloat32Array([0.0, 0.06, 0.2, 0.4, 0.6, 0.8, 1.0])
	tones.colors = PackedColorArray([Color(0.0, 0.0, 0.0), Color(0.030, 0.038, 0.050), Color(0.150, 0.162, 0.176),
		Color(0.392, 0.390, 0.386), Color(0.642, 0.624, 0.592), Color(0.866, 0.840, 0.794), Color(1.0, 0.985, 0.95)])
	var out := GradientTexture1D.new()
	out.gradient = tones
	out.width = 256
	return out

func _make_air() -> void:
	# Rays: a sheet over the whole view.
	rays = MeshInstance3D.new()
	var sheet := QuadMesh.new()
	sheet.size = Vector2.ONE
	rays.mesh = sheet
	var streaming := ShaderMaterial.new()
	streaming.shader = load("res://scripts/terrain_rays.gdshader")
	streaming.render_priority = 100
	rays.material_override = streaming
	rays.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rays.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	rays.extra_cull_margin = 16000.0
	add_child(rays)
	# Motes: left where they drift, and made in a box that goes with the camera.
	motes = GPUParticles3D.new()
	motes.amount = 1400
	motes.lifetime = 12.0
	motes.preprocess = 12.0
	motes.randomness = 1.0
	motes.visibility_aabb = AABB(Vector3.ONE * -24.0, Vector3.ONE * 48.0)
	motes.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	motes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var drift := ParticleProcessMaterial.new()
	drift.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	drift.emission_box_extents = Vector3(15.0, 4.5, 15.0)
	drift.direction = Vector3(0.8, 0.12, 0.6)
	drift.spread = 25.0
	drift.initial_velocity_min = 0.12
	drift.initial_velocity_max = 0.5
	drift.gravity = Vector3(0.0, -0.015, 0.0)
	drift.scale_min = 0.012
	drift.scale_max = 0.045
	drift.turbulence_enabled = true
	drift.turbulence_noise_strength = 0.35
	drift.turbulence_noise_scale = 3.0
	drift.turbulence_influence_min = 0.03
	drift.turbulence_influence_max = 0.10
	var fade := Curve.new() # in and out of sight, never popping
	fade.add_point(Vector2(0.0, 0.0))
	fade.add_point(Vector2(0.15, 1.0))
	fade.add_point(Vector2(0.85, 1.0))
	fade.add_point(Vector2(1.0, 0.0))
	var fading := CurveTexture.new()
	fading.curve = fade
	drift.alpha_curve = fading
	motes.process_material = drift
	motes.draw_pass_1 = QuadMesh.new()
	var spark := ShaderMaterial.new()
	spark.shader = load("res://scripts/terrain_motes.gdshader")
	motes.material_override = spark
	add_child(motes)
	# The finish, under the words on the screen.
	var layer := CanvasLayer.new()
	layer.layer = 0
	add_child(layer)
	finish = ColorRect.new()
	finish.set_anchors_preset(Control.PRESET_FULL_RECT)
	finish.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var grade := ShaderMaterial.new()
	grade.shader = load("res://scripts/terrain_finish.gdshader")
	finish.material = grade
	layer.add_child(finish)

func _light_air() -> void:
	# Rays and motes go with the camera, and are nothing in a cave, under water or without a sun.
	rays.position = camera.position
	motes.position = camera.position + Vector3.UP * 1.5
	var much := glare * (1.0 - shut) * (0.0 if underwater or not env.volumetric_fog_enabled else 1.0)
	rays.visible = much > 0.02 and camera.basis.z.dot(sun.basis.z) < -0.3
	motes.visible = much > 0.02
	rays.material_override.set_shader_parameter("strength", much * 0.85)
	motes.material_override.set_shader_parameter("strength", much * 1.6)

func _make_flow() -> void:
	# Which way air and water go over the ground: the wind, turned aside by what rises before it and drawn down
	# slopes, and on the pond a slow turn along its shore. And how high the ground is, for the mist to lie by.
	var size: float = ACROSS * terrain.chunk_size()
	var n := FLOW_ACROSS
	var high := PackedFloat32Array()
	high.resize(n * n)
	for j in n:
		for i in n:
			high[j * n + i] = _ground_at((i + 0.5) * size / n, (j + 0.5) * size / n)
	var img := Image.create(n, n, false, Image.FORMAT_RGBAH)
	var gap := size / n
	for j in n:
		for i in n:
			var h := high[j * n + i]
			var rise := Vector2(high[j * n + mini(i + 1, n - 1)] - high[j * n + maxi(i - 1, 0)], high[mini(j + 1, n - 1) * n + i] - high[maxi(j - 1, 0) * n + i]) / (gap * 2.0)
			var way := Vector2(0.8, 0.6)
			var steep := rise.length()
			if steep > 0.01:
				var up := rise / steep
				way -= up * maxf(way.dot(up), 0.0) * minf(steep * 2.5, 1.0)
				way -= up * minf(steep, 0.8) * 0.7
			var off := Vector2((i + 0.5) * gap - pond_at.x, (j + 0.5) * gap - pond_at.z)
			if h < water_y + 0.4 and off.length() < 60.0:
				way = way * 0.35 + off.orthogonal().normalized() * 0.6 * minf(off.length() / 8.0, 1.0)
				h = maxf(h, water_y)
			img.set_pixel(i, j, Color(way.x, way.y, h))
	var flow := ImageTexture.create_from_image(img)
	for carried: ShaderMaterial in [mist, water_material]:
		carried.set_shader_parameter("flow", flow)
		carried.set_shader_parameter("across", size)
	var small := FastNoiseLite.new()
	small.frequency = 0.02
	small.fractal_octaves = 4
	var ripples := NoiseTexture2D.new()
	ripples.width = 256
	ripples.height = 256
	ripples.seamless = true
	ripples.as_normal_map = true
	ripples.bump_strength = 6.0
	ripples.generate_mipmaps = true
	ripples.noise = small
	water_material.set_shader_parameter("ripples", ripples)

func _ground_at(x: float, z: float) -> float:
	var top: float = UP_CHUNKS * terrain.chunk_size()
	var down: float = terrain.raycast(Vector3(x, top - 1.0, z), Vector3.DOWN, top)
	return top - 1.0 - maxf(down, 0.0)

func _make_water() -> void:
	# The hollow holds a pond. It is filled to just under where it would spill, and its shore is found
	# by walking out from the middle each way until the ground comes up out of the water (`Pool` in the terrain crate).
	var pond: Dictionary = terrain.pond()
	pond_at = pond["at"]
	water_y = pond_at.y
	pond_shore = pond["shore"]
	# The sheet of water runs a little way in under the shore all round, so no edge of it shows.
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	for k in POND_SPOKES:
		var j := (k + 1) % POND_SPOKES
		verts.append(Vector3.ZERO)
		verts.append(Vector3(cos(j * TAU / POND_SPOKES), 0.0, sin(j * TAU / POND_SPOKES)) * (pond_shore[j] + 2.0))
		verts.append(Vector3(cos(k * TAU / POND_SPOKES), 0.0, sin(k * TAU / POND_SPOKES)) * (pond_shore[k] + 2.0))
		for i in 3:
			normals.append(Vector3.UP)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	var sheet := ArrayMesh.new()
	sheet.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	water = MeshInstance3D.new()
	water.mesh = sheet
	water.material_override = water_material
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	water.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	water.position = pond_at
	add_child(water)
	var reach := 0.0
	for out in pond_shore:
		reach = maxf(reach, out)
	material.set_shader_parameter("pond", Vector4(pond_at.x, water_y, pond_at.z, reach + 4.0))
	mist.set_shader_parameter("level", water_y + 0.5)

func water_over(p: Vector3) -> float:
	# How deep the water is over a point: nothing outside the pond, or above its surface.
	if p.y >= water_y:
		return 0.0
	var off := Vector2(p.x - pond_at.x, p.z - pond_at.z)
	var spoke := fposmod(off.angle(), TAU) / TAU * POND_SPOKES
	var k := int(spoke) % POND_SPOKES
	var reach: float = lerpf(pond_shore[k], pond_shore[(k + 1) % POND_SPOKES], spoke - floorf(spoke)) + 1.0
	return water_y - p.y if off.length() < reach else 0.0

func _make_body() -> void:
	camera = Camera3D.new()
	camera.fov = 70.0
	camera.near = 0.08
	camera.far = 900.0
	# Eyes that take a moment to get used to the dark of a cave, and to the day outside it.
	eyes = CameraAttributesPractical.new()
	eyes.auto_exposure_enabled = true
	eyes.auto_exposure_speed = 0.7
	eyes.auto_exposure_scale = 0.4
	camera.attributes = eyes
	add_child(camera)
	camera.make_current()

	# What stands in for the player's figure in third person.
	body = MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = RADIUS
	capsule.height = STAND
	body.mesh = capsule
	var skin := StandardMaterial3D.new()
	skin.albedo_color = Color(0.55, 0.5, 0.45)
	skin.roughness = 0.9
	body.material_override = skin
	body.visible = false
	add_child(body)

	lamp = OmniLight3D.new()
	lamp.light_color = Color(1.0, 0.78, 0.5)
	lamp.light_energy = 2.2
	lamp.omni_range = 14.0
	lamp.light_volumetric_fog_energy = 0.15 # or the mist in a cave is all that is seen
	lamp.shadow_enabled = true
	lamp.visible = false
	add_child(lamp)

func _make_help() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	help = Label.new()
	help.position = Vector2(12.0, 8.0)
	help.add_theme_font_size_override("font_size", 13)
	layer.add_child(help)
	notice = Label.new()
	notice.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	notice.grow_horizontal = Control.GROW_DIRECTION_BOTH
	notice.position.y += 40.0
	notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	notice.add_theme_font_size_override("font_size", 20)
	notice.add_theme_constant_override("outline_size", 6)
	notice.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.7))
	layer.add_child(notice)
	var dot := ColorRect.new()
	dot.color = Color(1.0, 1.0, 1.0, 0.7)
	dot.size = Vector2(3.0, 3.0)
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE # a taken mouse sits right on it: it must not swallow clicks and looking
	dot.set_anchors_preset(Control.PRESET_CENTER)
	dot.position = Vector2(-1.5, -1.5)
	layer.add_child(dot)

# ---- sound ----

func _sound_file(path: String) -> AudioStream:
	return load(path) if ResourceLoader.exists(path) else null

func _make_sound() -> void:
	# Everything in the world is heard through one bus, whose echo is set by where the listener stands.
	var bus := AudioServer.bus_count
	AudioServer.add_bus()
	AudioServer.set_bus_name(bus, "World")
	AudioServer.set_bus_send(bus, "Master")
	reverb = AudioEffectReverb.new()
	reverb.dry = 1.0
	reverb.wet = 0.0
	reverb.room_size = 0.4
	reverb.damping = 0.45
	reverb.spread = 0.9
	AudioServer.add_bus_effect(bus, reverb)

	for kind in ["grass", "road", "stone"]:
		var takes: Array = []
		for i in range(1, 7):
			var s := _sound_file("res://sounds/sfx/step_%s_%d.ogg" % [kind, i])
			if s != null:
				takes.append(s)
		steps[kind] = takes
	for i in range(1, 7):
		var w := _sound_file("res://sounds/sfx/step_water_%d.ogg" % i)
		if w != null:
			wet_steps.append(w)
	splash_sound = _sound_file("res://sounds/sfx/splash.ogg")
	# Under water everything is heard dull.
	var dull := AudioEffectLowPassFilter.new()
	dull.cutoff_hz = 700.0
	AudioServer.add_bus_effect(bus, dull)
	muffle = AudioServer.get_bus_effect_count(bus) - 1
	AudioServer.set_bus_effect_enabled(bus, muffle, false)
	dig_sound = _sound_file("res://sounds/sfx/break.ogg")
	fill_sound = _sound_file("res://sounds/sfx/place.ogg")
	for i in 6:
		var v := AudioStreamPlayer.new()
		v.bus = "World"
		add_child(v)
		voices.append(v)
	wind = _loop("res://sounds/ambience/wind.ogg")
	birds = _loop("res://sounds/ambience/forest.ogg")

func _loop(path: String) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.bus = "World"
	p.volume_db = -60.0
	add_child(p)
	var s := _sound_file(path)
	if s != null:
		s.set("loop", true)
		p.stream = s
		p.play()
	return p

func _play(stream: AudioStream, db: float, pitch: float) -> void:
	if stream == null or not sound_on:
		return
	var v := voices[next_voice]
	next_voice = (next_voice + 1) % voices.size()
	v.stream = stream
	v.volume_db = db
	v.pitch_scale = pitch
	v.play()

func _footstep(db: float, pitch: float) -> void:
	var under: int = terrain.material_under(pos + Vector3.UP * 0.3, 1.5)
	if under < 0:
		return
	steps_taken += 1
	if water_over(pos) > 0.05:
		# Wading: it is the water that is heard.
		last_step = "water"
		if not wet_steps.is_empty():
			_play(wet_steps[randi() % wet_steps.size()], db + 3.0, pitch * randf_range(0.94, 1.06))
		return
	last_step = MATERIALS[mini(under, 3)]
	var takes: Array = steps.get(STEP_SOUND[mini(under, 3)], [])
	if not takes.is_empty():
		_play(takes[randi() % takes.size()], db, pitch * randf_range(0.94, 1.06))

func _listen(delta: float) -> void:
	listen_wait -= delta
	if listen_wait > 0.0:
		return
	listen_wait = 0.2
	var e: Vector2 = terrain.enclosure(_eye(), 24.0)
	var now := clampf((e.x - 0.3) / 0.55, 0.0, 1.0)
	shut = lerpf(shut, now, 0.35)
	reverb.wet = 0.03 + shut * 0.45
	reverb.room_size = clampf(e.y / 14.0, 0.2, 0.9)
	var night := clampf(-sin((day - 0.25) * TAU) * 3.0, 0.0, 1.0)
	wind.volume_db = lerpf(-14.0, -46.0, shut) if sound_on else -80.0
	birds.volume_db = lerpf(-20.0, -70.0, maxf(shut, night)) if sound_on else -80.0

# ---- meshing ----

func _want(c: Vector3i) -> void:
	if not queued.has(c):
		queued[c] = true
		queue.append(c)

func _chunk_middle(c: Vector3i) -> Vector3:
	return (Vector3(c) + Vector3(0.5, 0.5, 0.5)) * terrain.chunk_size()

func _sort_queue() -> void:
	# Farthest first, so the nearest is at the end and comes off first.
	var from := pos
	queue.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		return _chunk_middle(a).distance_squared_to(from) > _chunk_middle(b).distance_squared_to(from))

func _mesh_some(budget_ms: float) -> void:
	var t0 := Time.get_ticks_usec()
	while not queue.is_empty() and float(Time.get_ticks_usec() - t0) < budget_ms * 1000.0:
		var c: Vector3i = queue.pop_back()
		queued.erase(c)
		_mesh_now(c)

func _arrays(d: Dictionary) -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = d["vertices"]
	arrays[Mesh.ARRAY_NORMAL] = d["normals"]
	arrays[Mesh.ARRAY_COLOR] = d["colors"]
	arrays[Mesh.ARRAY_INDEX] = d["indices"]
	return arrays

func _mesh_now(c: Vector3i) -> void:
	var d: Dictionary = terrain.mesh(c)
	stamps[c] = int(stamps.get(c, 0)) + 1
	coarse_due.erase(c)
	var mi: MeshInstance3D = meshes.get(c)
	if mi != null and mi.mesh != null:
		total_triangles -= int(mi.get_meta("triangles", 0))
	if d.is_empty():
		if mi != null:
			mi.queue_free()
			meshes.erase(c)
		_drop_grass(c)
		_uproot(c)
		return
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _arrays(d))
	if mi == null:
		mi = MeshInstance3D.new()
		mi.material_override = material
		add_child(mi)
		meshes[c] = mi
	mi.mesh = mesh
	if mi.has_meta("bare"):
		mi.remove_meta("bare")
	mi.set_meta("triangles", int(d["triangles"]))
	coarse_due[c] = Time.get_ticks_msec() + int(COARSE_AFTER * 1000.0)
	if plants.has(c):
		plants_old[c] = true
	total_triangles += int(d["triangles"])
	# Grass grows from the mesh, so ground that is dug or covered loses or gains it with the mesh.
	if grass.has(c) or _chunk_middle(c).distance_to(pos) < GRASS_NEAR:
		_grow_grass(c, d)

# Each chunk's coarser versions, for when it is far off: the engine picks one by how big it is on the
# screen, in the sun's shadow too. The simplifier leaves a mesh's open edges alone, so neighbours at
# different levels still meet; the odd version that did move an edge is left out. Made on other threads once a chunk has stopped changing.
static func _coarsen(arrays: Array, out: Dictionary) -> void:
	var im := ImporterMesh.new()
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays)
	im.generate_lods(60.0, 25.0, [])
	var lods := {}
	var edge := _open_edge(arrays[Mesh.ARRAY_INDEX], arrays[Mesh.ARRAY_VERTEX])
	for i in im.get_surface_lod_count(0):
		var indices := im.get_surface_lod_indices(0, i)
		if _open_edge(indices, arrays[Mesh.ARRAY_VERTEX]) == edge:
			lods[im.get_surface_lod_size(0, i)] = indices
	out["lods"] = lods

static func _open_edge(indices: PackedInt32Array, verts: PackedVector3Array) -> Dictionary:
	# The sides of triangles that no other triangle shares.
	var open := {}
	for i in range(0, indices.size(), 3):
		for k in 3:
			var a := verts[indices[i + k]]
			var b := verts[indices[i + (k + 1) % 3]]
			if not open.erase([b, a]):
				open[[a, b]] = true
	return open

func _start(kind: String, c: Vector3i, out: Dictionary, work: Callable) -> void:
	jobs.append({"id": WorkerThreadPool.add_task(work), "kind": kind, "chunk": c, "stamp": int(stamps.get(c, 0)), "out": out})

func _tend_jobs() -> void:
	# What other threads have finished: handing it to the card is this thread's to do. All the grass at once, so none
	# is left hanging where the ground has just been dug away, and coarser ground, which nobody waits for, one a frame.
	var coarse_done := false
	for i in range(jobs.size() - 1, -1, -1):
		var j: Dictionary = jobs[i]
		if not WorkerThreadPool.is_task_completed(j["id"]) or (coarse_done and j["kind"] == "coarse"):
			continue
		WorkerThreadPool.wait_for_task_completion(j["id"])
		jobs.remove_at(i)
		var c: Vector3i = j["chunk"]
		var fresh: bool = j["stamp"] == int(stamps.get(c, 0))
		if j["kind"] == "grass":
			growing.erase(c)
			if meshes.has(c):
				_plant(c, j["out"]["buffer"])
				if not fresh: # the ground has changed since: this is nearer right than what was there, and again
					meshes[c].remove_meta("bare")
					var again: Dictionary = terrain.mesh(c)
					if not again.is_empty():
						_grow_grass(c, again)
		elif j["kind"] == "plants":
			planting.erase(c)
			if meshes.has(c):
				_set_plants(c, j["out"]["found"])
				if not fresh:
					plants_old[c] = true
		elif fresh and meshes.has(c):
			coarse_done = true
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, j["out"]["arrays"], [], j["out"]["lods"])
			meshes[c].mesh = mesh
	if jobs.size() >= JOBS_MOST or not queue.is_empty():
		return
	var now := Time.get_ticks_msec()
	for c in coarse_due:
		if coarse_due[c] <= now:
			coarse_due.erase(c)
			var d: Dictionary = terrain.mesh(c)
			if not d.is_empty():
				var arrays := _arrays(d)
				var out := {"arrays": arrays}
				_start("coarse", c, out, _coarsen.bind(arrays, out))
			break

func _exit_tree() -> void:
	if online and terrain != null:
		terrain.leave()
	for j in jobs:
		WorkerThreadPool.wait_for_task_completion(j["id"])
	jobs.clear()

func _edited(chunks: Array) -> void:
	# What was just changed is meshed at once, so the hole is there the frame it is dug.
	for c in chunks:
		queued.erase(c)
		queue.erase(c)
		_mesh_now(c)
	# Anything resting on ground that has changed may no longer be resting.
	for b in boulders:
		b["still"] = false

func _disturb(at: Vector3, r: float) -> void:
	# Ground cut or heaped here may not stand as it was left: let it slump until it is at rest.
	for site in settling:
		if site["at"].distance_to(at) < 1.5:
			site["r"] = maxf(site["r"], r)
			site["calls"] = 0
			return
	if settling.size() >= 6:
		settling.pop_front()
	settling.append({"at": at, "r": r, "wait": 0, "calls": 0})

func _settle() -> void:
	# A few rounds at each site every few ticks, so a pit's sides are seen to fall in over a second or two.
	for i in range(settling.size() - 1, -1, -1):
		var site: Dictionary = settling[i]
		site["wait"] -= 1
		if site["wait"] > 0:
			continue
		site["wait"] = SETTLE_EVERY
		site["calls"] += 1
		var changed: Array = terrain.settle(site["at"], site["r"], SETTLE_ROUNDS)
		if changed.is_empty() or site["calls"] > 400:
			settling.remove_at(i)
		else:
			slumps += 1
			_edited(changed)

# ---- grass ----

static func _pick(i: int, k: int) -> float:
	return fposmod(sin(i * 91.7 + k * 47.3) * 43758.5453, 1.0)

func _make_tuft(count: int, joints: int) -> ArrayMesh:
	# Blades rooted here and there over a patch, not from one point, each its own height and lean and drooping
	# over towards its tip. The last is a seed stalk (the shader stands it up in some tufts only).
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var ways := PackedVector2Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for i in count:
		var stalk := i == count - 1
		var low := i >= 10 # past the first ten, short undergrowth that covers the ground between them
		var a := i * 2.39996 + _pick(i, 1) * 0.9
		var root := Vector3(cos(a), 0.0, sin(a)) * 0.42 * sqrt(_pick(i, 8))
		var face := _pick(i, 2) * TAU
		var out := Vector3(cos(face), 0.0, sin(face))
		var across := Vector3(-sin(face), 0.0, cos(face))
		var tall := 0.72 if stalk else (lerpf(0.09, 0.22, _pick(i, 3)) if low else lerpf(0.22, 0.5, _pick(i, 3)))
		var lean := 0.06 if stalk else tall * lerpf(0.1, 0.75, _pick(i, 4))
		var droop := 0.03 if stalk else lean * lerpf(0.15, 0.6, _pick(i, 5))
		# Fewer blades and joints stand for the same grass, so each is a little wider.
		var wide := (0.0035 if stalk else lerpf(0.0042, 0.0078, _pick(i, 6))) * (1.0 + (3 - joints) * 0.3)
		var number := 1.0 if stalk else _pick(i, 7) * 0.98
		var base := verts.size()
		for j in joints + 1:
			var t := float(j) / joints
			var at := root + out * lean * t * t + Vector3.UP * (tall * t - droop * t * t * t)
			var along := out * lean * 2.0 * t + Vector3.UP * (tall - droop * 3.0 * t * t)
			var normal := across.cross(along).normalized()
			if normal.y < 0.0:
				normal = -normal
			var half := wide * (1.0 - pow(t, 2.2))
			if stalk and t > 0.5 and j < joints:
				half = 0.0075 # the seed head
			for edge in ([-1.0, 1.0] if j < joints else [0.0]):
				verts.append(at + across * half * edge)
				normals.append((normal + across * edge * 0.45).normalized())
				uvs.append(Vector2(edge, t))
				ways.append(Vector2(across.x, across.z))
				colors.append(Color(1.0, 1.0, 1.0, number))
		for j in joints:
			var n := base + j * 2
			if j < joints - 1:
				indices.append_array([n, n + 1, n + 2, n + 1, n + 3, n + 2])
			else:
				indices.append_array([n, n + 1, n + 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = ways
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m

static func _patch(x: float, z: float) -> float:
	# Broad smooth patches over the ground, 0 to 1.
	var i := Vector2(floorf(x), floorf(z))
	var f := Vector2(x - i.x, z - i.y)
	f = f * f * (Vector2(3.0, 3.0) - 2.0 * f)
	var a := _scatter(Vector3(i.x, 0.0, i.y), 3)
	var b := _scatter(Vector3(i.x + 1.0, 0.0, i.y), 3)
	var c := _scatter(Vector3(i.x, 0.0, i.y + 1.0), 3)
	var d := _scatter(Vector3(i.x + 1.0, 0.0, i.y + 1.0), 3)
	return lerpf(lerpf(a, b, f.x), lerpf(c, d, f.x), f.y)

static func _scatter(p: Vector3, k: int) -> float:
	# A repeatable number from 0 to 1 for a place, so grass is where it was after a remesh.
	return fposmod(sin(p.x * 127.1 + p.z * 311.7 + p.y * 74.7 + k * 19.19) * 43758.5453, 1.0)

func _drop_grass(c: Vector3i) -> void:
	var g: MultiMeshInstance3D = grass.get(c)
	if g != null:
		blades -= g.multimesh.instance_count * 30
		g.queue_free()
		grass.erase(c)

func _grow_grass(c: Vector3i, d: Dictionary) -> void:
	# Worked out on another thread. What grew there before stays until the new is ready, a frame or two.
	# One at a time for each chunk: ground still changing is looked at again when the one under way is done.
	if growing.has(c):
		return
	var out := {}
	growing[c] = true
	_start("grass", c, out, _lay_out_grass.bind(d, out))

func _lay_out_grass(d: Dictionary, out: Dictionary) -> void:
	# On another thread: reads only `d` and the pond, which does not change once made.
	var verts: PackedVector3Array = d["vertices"]
	var normals: PackedVector3Array = d["normals"]
	var colors: PackedColorArray = d["colors"]
	var indices: PackedInt32Array = d["indices"]
	# A tuft to each triangle, somewhere on the triangle itself, so its root is on the ground whatever the slope and
	# never out past a lip. In an order with no pattern to it, so drawing only the first so many thins it evenly.
	var spots: Array[Vector2] = []
	for t in range(0, indices.size(), 3):
		var i := indices[t]
		var j := indices[t + 1]
		var k := indices[t + 2]
		# Only where the ground is grass, near enough level for it to hold, and not under the pond.
		# It thins out, and does not stop dead, where the ground turns to something else.
		var turf := minf(colors[i].r, minf(colors[j].r, colors[k].r))
		if turf < 0.3 + 0.6 * _scatter((verts[i] + verts[j] + verts[k]) / 3.0, 53):
			continue
		if minf(normals[i].y, minf(normals[j].y, normals[k].y)) < 0.8 or water_over(verts[i]) > 0.0:
			continue
		spots.append(Vector2(_scatter((verts[i] + verts[j] + verts[k]) / 3.0, 41), t))
	spots.sort()
	# As the engine lays a MultiMesh out: twelve numbers of transform by rows, then four of colour.
	var buffer := PackedFloat32Array()
	buffer.resize(spots.size() * 16)
	var o := 0
	for spot in spots:
		var t := int(spot.y)
		var a := verts[indices[t]]
		var b := verts[indices[t + 1]]
		var c := verts[indices[t + 2]]
		var v := (a + b + c) / 3.0
		var along := _scatter(v, 0)
		var up := _scatter(v, 7)
		if along + up > 1.0:
			along = 1.0 - along
			up = 1.0 - up
		var root := a + (b - a) * along + (c - a) * up
		# Taller and shorter, drier and lusher, in patches with some of each everywhere.
		var tall := 0.55 + 0.75 * _patch(v.x * 0.16, v.z * 0.16) + 0.35 * _scatter(v, 13)
		tall *= lerpf(0.45, 1.0, smoothstep(0.3, 0.95, minf(colors[indices[t]].r, minf(colors[indices[t + 1]].r, colors[indices[t + 2]].r))))
		var dry := clampf(_patch(v.x * 0.07 + 40.0, v.z * 0.07) * 1.3 - 0.25 + 0.3 * _scatter(v, 17), 0.0, 1.0)
		var lush := clampf(_patch(v.x * 0.11, v.z * 0.11 + 70.0) * 1.2 - dry * 0.6, 0.0, 1.0)
		var turn := _scatter(v, 23) * TAU
		var cs := cos(turn)
		var sn := sin(turn)
		# Its foot lies along the slope, so every blade's root is on the ground, while the blades stand upright.
		var n := (c - a).cross(b - a).normalized()
		if n.y < 0.0:
			n = -n
		var sx := -n.x / maxf(n.y, 0.5)
		var sz := -n.z / maxf(n.y, 0.5)
		buffer[o] = cs
		buffer[o + 2] = sn
		buffer[o + 3] = root.x
		buffer[o + 4] = cs * sx - sn * sz
		buffer[o + 5] = tall
		buffer[o + 6] = sn * sx + cs * sz
		buffer[o + 7] = root.y - 0.02
		buffer[o + 8] = -sn
		buffer[o + 10] = cs
		buffer[o + 11] = root.z
		buffer[o + 12] = _scatter(v, 31)
		buffer[o + 13] = dry
		buffer[o + 14] = lush
		buffer[o + 15] = 1.0
		o += 16
	out["buffer"] = buffer

func _plant(c: Vector3i, buffer: PackedFloat32Array) -> void:
	_drop_grass(c)
	if buffer.is_empty():
		meshes[c].set_meta("bare", true) # nothing grows here; do not look again until it is remeshed
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = tufts[2]
	mm.instance_count = buffer.size() / 16
	mm.buffer = buffer
	var g := MultiMeshInstance3D.new()
	g.multimesh = mm
	g.material_override = grass_material
	g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Out of the bounce light's reckoning: it goes over everything in it again as the player moves, and half a
	# million blades made every few steps a slow frame. The ground under them is what light bounces off.
	g.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	g.visibility_range_end = GRASS_FAR
	add_child(g)
	grass[c] = g
	blades += mm.instance_count * 30
	_thin(g, _chunk_middle(c).distance_to(pos))

func _thin(g: MultiMeshInstance3D, far: float) -> void:
	var share := lerpf(1.0, GRASS_THIN, clampf((far - GRASS_FULL) / (GRASS_FAR - GRASS_FULL), 0.0, 1.0))
	var mesh := tufts[0 if far < GRASS_FINE else (1 if far < GRASS_PLAIN else 2)]
	if g.multimesh.mesh != mesh:
		g.multimesh.mesh = mesh
	g.multimesh.visible_instance_count = int(g.multimesh.instance_count * share)

func _tend_grass(delta: float) -> void:
	# Grass comes and goes with distance, a chunk a look so it never costs a frame.
	grass_wait -= delta
	if grass_wait > 0.0 or not queue.is_empty():
		return
	grass_wait = 0.08
	# The nearest without any goes first, so what is underfoot is never the last to grow.
	var best := GRASS_NEAR
	var next = null
	var across: float = terrain.chunk_size()
	var from: Vector3 = pos - Vector3.ONE * across * 0.5
	for c in meshes:
		var far := (Vector3(c) * across).distance_to(from)
		if far > GRASS_FAR:
			if grass.has(c):
				_drop_grass(c)
		elif grass.has(c):
			_thin(grass[c], far)
		elif far < best and not growing.has(c) and not meshes[c].has_meta("bare"):
			best = far
			next = c
	if next != null and jobs.size() < JOBS_MOST:
		var d: Dictionary = terrain.mesh(next)
		if d.is_empty():
			meshes[next].set_meta("bare", true)
		else:
			_grow_grass(next, d)

# ---- plants and rocks ----

func _make_plants() -> void:
	var leaf := load("res://scripts/terrain_leaf.gdshader")
	for kind in PLANTS:
		var meshes_of: Array[ArrayMesh] = []
		var path := "%s%s/%s.gltf" % [MODELS, kind[0], kind[0]]
		if ResourceLoader.exists(path):
			var set_of: Node = load(path).instantiate()
			for part: MeshInstance3D in set_of.find_children("*", "MeshInstance3D", true, false):
				var wanted: bool = kind[1] == ""
				for word in String(kind[1]).split(",", false):
					wanted = wanted or word in String(part.name)
				if wanted:
					meshes_of.append(_lighter(part.mesh, kind[10], null if kind[11] else leaf))
			set_of.free()
		plant_kinds.append(meshes_of)

func _lighter(from: Mesh, most: int, leaf: Shader) -> ArrayMesh:
	# A scanned model with no more triangles than it needs, and plainer ones still for further off.
	var out := ArrayMesh.new()
	var whole := 0
	for i in from.get_surface_count():
		whole += from.surface_get_array_index_len(i) / 3
	for i in from.get_surface_count():
		var arrays := from.surface_get_arrays(i)
		if leaf != null:
			_pluck(arrays, int(float(most) * arrays[Mesh.ARRAY_INDEX].size() / 3.0 / whole))
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			out.surface_set_material(i, _green(from.surface_get_material(i), leaf))
			continue
		var im := ImporterMesh.new()
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays)
		im.generate_lods(60.0, 25.0, [])
		var share: float = float(most) * arrays[Mesh.ARRAY_INDEX].size() / whole # this surface's part of it, in indices over three
		var lods := {}
		for k in im.get_surface_lod_count(0):
			var fewer := im.get_surface_lod_indices(0, k)
			if arrays[Mesh.ARRAY_INDEX].size() / 3 > share:
				arrays[Mesh.ARRAY_INDEX] = fewer
			else:
				lods[im.get_surface_lod_size(0, k)] = fewer
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], lods)
		out.surface_set_material(i, from.surface_get_material(i))
	return out

func _green(skin: BaseMaterial3D, leaf: Shader) -> ShaderMaterial:
	var green := ShaderMaterial.new()
	green.shader = leaf
	green.set_shader_parameter("colour", skin.albedo_texture)
	green.set_shader_parameter("bumps", skin.normal_texture)
	green.set_shader_parameter("arm", skin.roughness_texture)
	return green

static func _pluck(arrays: Array, most: int) -> void:
	# Fewer leaves on a plant that has too many: whole ones go, the smallest first and by chance, and the small ones
	# left are drawn larger to cover for them. (Simplifying a mesh, right for rocks, runs leaves together.)
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	if indices.size() / 3 <= most:
		return
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	# Which leaf each corner belongs to: corners joined by a triangle, or at the same place, are on the same one.
	var on := PackedInt32Array()
	on.resize(verts.size())
	var first := {}
	for i in verts.size():
		on[i] = first.get_or_add(verts[i], i)
	var top := func(i: int) -> int:
		while on[i] != i:
			on[i] = on[on[i]]
			i = on[i]
		return i
	for t in range(0, indices.size(), 3):
		var a: int = top.call(indices[t])
		on[top.call(indices[t + 1])] = a
		on[top.call(indices[t + 2])] = a
	var leaves := {} # its number -> its triangles
	var area := {}
	for t in range(0, indices.size(), 3):
		var l: int = top.call(indices[t])
		leaves.get_or_add(l, []).append(t)
		area[l] = float(area.get(l, 0.0)) + (verts[indices[t + 1]] - verts[indices[t]]).cross(verts[indices[t + 2]] - verts[indices[t]]).length()
	var order := leaves.keys()
	var worth := {}
	for l in order:
		worth[l] = area[l] / leaves[l].size() * (0.4 + _pick(l % 9973, 5)) # what it covers for what it costs
	order.sort_custom(func(a: int, b: int) -> bool: return worth[a] > worth[b])
	var kept := PackedInt32Array()
	var seen := 0.0
	var all := 0.0
	for l in order:
		all += area[l]
		if (kept.size() / 3 + leaves[l].size()) <= most:
			seen += area[l]
			for t in leaves[l]:
				kept.append_array([indices[t], indices[t + 1], indices[t + 2]])
	arrays[Mesh.ARRAY_INDEX] = kept
	var grow := clampf(sqrt(all / maxf(seen, 0.000001)), 1.0, 1.5)
	if order.size() < 40 or grow < 1.03:
		return
	var middle := {}
	var many := {}
	for i in verts.size():
		var l: int = top.call(i)
		middle[l] = middle.get(l, Vector3.ZERO) + verts[i]
		many[l] = int(many.get(l, 0)) + 1
	for i in verts.size():
		var l: int = top.call(i)
		var m: Vector3 = middle[l] / many[l]
		verts[i] = m + (verts[i] - m) * grow
	arrays[Mesh.ARRAY_VERTEX] = verts

func _scatter_plants(d: Dictionary, out: Dictionary) -> void:
	# On another thread, like the grass: reads only `d` and the pond.
	var verts: PackedVector3Array = d["vertices"]
	var normals: PackedVector3Array = d["normals"]
	var colors: PackedColorArray = d["colors"]
	var indices: PackedInt32Array = d["indices"]
	var found: Array[PackedFloat32Array] = []
	for k in PLANTS.size():
		found.append(PackedFloat32Array())
	for t in range(0, indices.size(), 3):
		var i := indices[t]
		var at := (verts[i] + verts[indices[t + 1]] + verts[indices[t + 2]]) / 3.0
		var n := normals[i]
		if n.y < 0.72:
			continue
		var roll := _scatter(at, 61) # one thing at most to a triangle
		for k in PLANTS.size():
			var kind: Array = PLANTS[k]
			roll -= kind[3]
			if roll >= 0.0:
				continue
			var turf := colors[i].r
			if (kind[2] == 0 and turf < 0.75) or water_over(at) > 0.0:
				break
			# Kinds keep to patches of their own.
			if _patch(at.x * 0.09 + k * 17.3, at.z * 0.09 - k * 9.1) * 0.75 + _patch(at.x * 0.4 + k * 5.0, at.z * 0.4) * 0.25 < 1.0 - kind[4] * 1.15:
				break
			var size := lerpf(kind[5], kind[6], pow(_scatter(at, 67), 1.6))
			var turn := _scatter(at, 71) * TAU
			# Plants stand nearly upright; rocks lie to the slope.
			var up := n if kind[11] else Vector3.UP.lerp(n, 0.35).normalized()
			var side := Vector3(cos(turn), 0.0, sin(turn))
			side = (side - up * side.dot(up)).normalized()
			var b := Basis(side, up, side.cross(up)) * size
			var p := at - up * size * float(kind[7])
			found[k].append_array([b.x.x, b.y.x, b.z.x, p.x, b.x.y, b.y.y, b.z.y, p.y, b.x.z, b.y.z, b.z.z, p.z])
			break
	out["found"] = found

func _set_plants(c: Vector3i, found: Array) -> void:
	_uproot(c)
	var nodes: Array[MultiMeshInstance3D] = []
	var rocks: Array[Vector4] = []
	for k in PLANTS.size():
		var buffer: PackedFloat32Array = found[k]
		var meshes_of: Array = plant_kinds[k]
		if buffer.is_empty() or meshes_of.is_empty():
			continue
		var kind: Array = PLANTS[k]
		# Two models of a set to a chunk at most, each drawn in one go.
		var many := buffer.size() / 12
		var halves := [buffer] if many < 4 else [buffer.slice(0, many / 2 * 12), buffer.slice(many / 2 * 12)]
		for h in halves.size():
			var which := int(_scatter(Vector3(c), 80 + k * 2 + h) * meshes_of.size()) % meshes_of.size()
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = meshes_of[which]
			mm.instance_count = halves[h].size() / 12
			mm.buffer = halves[h]
			var g := MultiMeshInstance3D.new()
			g.multimesh = mm
			g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if kind[9] else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			g.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			g.visibility_range_end = float(kind[8])
			g.visibility_range_end_margin = 4.0
			add_child(g)
			nodes.append(g)
			if kind[11]:
				var box: AABB = mm.mesh.get_aabb()
				for i in mm.instance_count:
					var place := mm.get_instance_transform(i)
					var size := place.basis.x.length()
					var middle := place * box.get_center()
					rocks.append(Vector4(middle.x, middle.y + box.size.y * size * 0.4, middle.z, minf(box.size.x, box.size.z) * size * 0.42))
	plants[c] = nodes
	if not rocks.is_empty():
		stones_at[c] = rocks

func _uproot(c: Vector3i) -> void:
	for g in plants.get(c, []):
		g.queue_free()
	plants.erase(c)
	plants_old.erase(c)
	stones_at.erase(c)

func _tend_plants(delta: float) -> void:
	# The nearest chunk that has none yet, or whose ground has changed.
	plant_wait -= delta
	if plant_wait > 0.0 or not queue.is_empty() or jobs.size() >= JOBS_MOST:
		return
	plant_wait = 0.05
	var best := PLANTS_FAR
	var next = null
	var across: float = terrain.chunk_size()
	var from: Vector3 = pos - Vector3.ONE * across * 0.5
	for c in meshes:
		if planting.has(c) or (plants.has(c) and not plants_old.has(c)):
			continue
		var far := (Vector3(c) * across).distance_to(from)
		if far < best:
			best = far
			next = c
	if next == null:
		return
	plants_old.erase(next)
	var d: Dictionary = terrain.mesh(next)
	if d.is_empty():
		_set_plants(next, PLANTS.map(func(_k: Array) -> PackedFloat32Array: return PackedFloat32Array()))
		return
	planting[next] = true
	var out := {}
	_start("plants", next, out, _scatter_plants.bind(d, out))

func _rocks_near() -> PackedVector4Array:
	# The rocks close enough to be walked into.
	var near := PackedVector4Array()
	var c := Vector3i((pos / float(terrain.chunk_size())).floor())
	for dx in [-1, 0, 1]:
		for dy in [-1, 0, 1]:
			for dz in [-1, 0, 1]:
				for rock: Vector4 in stones_at.get(c + Vector3i(dx, dy, dz), []):
					if Vector2(pos.x - rock.x, pos.z - rock.z).length() < rock.w + 2.0:
						near.append(rock)
	return near

# ---- holding the frame rate ----

func _govern(delta: float) -> void:
	# The 3D view is drawn at as much of the window's resolution as keeps the game smooth on this machine and
	# sharpened up to size; the help and the dot stay at full size. As main.gd's does it: down at once, by as
	# much as the frame rate says is wanted, back up a step only after it has run well for a while.
	if not governed or not queue.is_empty():
		gov_t = 0.0
		gov_n = 0
		return
	gov_t += delta
	gov_n += 1
	if gov_t < 1.0:
		return
	var fps := gov_n / gov_t
	gov_cap_for = maxf(0.0, gov_cap_for - gov_t)
	if fps < 54.0 and gov_scale > 0.5:
		_draw_at(maxf(0.5, gov_scale - clampf(gov_scale * (1.0 - sqrt(fps / 60.0)), 0.05, 0.25)))
		gov_cap = gov_scale
		gov_cap_for = 60.0
		gov_wait = 8.0
	elif fps > 58.0:
		gov_wait -= gov_t
		if gov_wait <= 0.0 and gov_scale < 1.0 and (gov_cap_for <= 0.0 or gov_scale + 0.05 <= gov_cap + 0.001):
			_draw_at(minf(1.0, gov_scale + 0.05))
			gov_wait = 8.0
	gov_t = 0.0
	gov_n = 0

func _draw_at(share: float) -> void:
	gov_scale = share
	var vp := get_viewport()
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if share < 0.99 else Viewport.SCALING_3D_MODE_BILINEAR
	vp.scaling_3d_scale = share
	vp.msaa_3d = Viewport.MSAA_DISABLED # over this much grass it cost more than anything else in the picture
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA

# ---- input ----

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		yaw -= event.relative.x * 0.0024
		pitch = clampf(pitch - event.relative.y * 0.0024, -1.5, 1.5)
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		act_wait = 0.4 # the click that takes the mouse does not dig
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_ESCAPE:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			KEY_V:
				third_person = not third_person
			KEY_L:
				lamp.visible = not lamp.visible
			KEY_G:
				env.sdfgi_enabled = not env.sdfgi_enabled
				env.ssil_enabled = not env.sdfgi_enabled
			KEY_F:
				env.volumetric_fog_enabled = not env.volumetric_fog_enabled
				_air()
			KEY_C:
				finish.visible = not finish.visible
				env.adjustment_enabled = finish.visible
			KEY_X:
				eyes.auto_exposure_enabled = not eyes.auto_exposure_enabled
			KEY_N:
				camera_motion = not camera_motion
			KEY_M:
				sound_on = not sound_on
			KEY_B when not online: # boulders are not shared yet
				throw_boulder(_eye() + _look() * 1.2, _look() * THROW + vel, randf_range(0.3, 0.65))
			KEY_R:
				governed = not governed
				_draw_at(1.0)
			KEY_F1:
				help.visible = not help.visible
			KEY_1:
				fill_with = 0
			KEY_2:
				fill_with = 1
			KEY_3:
				fill_with = 2
			KEY_4:
				fill_with = 3
			KEY_BRACKETLEFT:
				brush = maxf(brush - 0.25, 0.5)
			KEY_BRACKETRIGHT:
				brush = minf(brush + 0.25, 6.0)

func _active() -> bool:
	# Walking needs only the window in front; looking about and digging need the mouse taken.
	return always_active or get_window().has_focus()

func _look() -> Vector3:
	return Vector3(-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))

func _height() -> float:
	return CROUCH if crouching else STAND

func _eye() -> Vector3:
	return pos + Vector3.UP * (_height() - EYE_BELOW_TOP)

func _tools(delta: float) -> void:
	act_wait -= delta
	if online:
		return # the server digs: _keys tells it to
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED or act_wait > 0.0:
		return
	var dig := Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
	var fill := Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	var smooth := Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE)
	var flatten := Input.is_physical_key_pressed(KEY_Q)
	if not (dig or fill or smooth or flatten):
		return
	var from := _eye()
	var dir := _look()
	var t: float = terrain.raycast(from, dir, REACH)
	if t < 0.0:
		return
	var hit := from + dir * t
	act_wait = 0.12
	var under: int = terrain.material_under(hit + Vector3.UP * 0.3, 2.0)
	if dig:
		_edited(terrain.dig(hit, brush))
		_disturb(hit, brush + 5.0)
		# Rock rings higher than soil.
		_play(dig_sound, -9.0, 1.25 if under == 2 else (0.8 if under == 3 else 0.95))
	elif fill:
		# Back from the surface a little, so the new ground stands on the old and not in the player.
		var at := hit - dir * brush * 0.4
		if at.distance_to(pos + Vector3.UP * _height() * 0.5) > brush + 1.0:
			_edited(terrain.fill(at, brush, fill_with))
			_disturb(at, brush + 5.0)
			_play(fill_sound, -10.0, 1.2 if fill_with == 2 else 0.9)
	elif flatten:
		# Level with the player's own feet, so holding it while walking lays a path.
		_edited(terrain.flatten(Vector3(hit.x, pos.y, hit.z), brush * 1.6, fill_with, 0.6))
	else:
		_edited(terrain.smooth(hit, brush * 1.5, 0.8))

# ---- the body ----

func _physics_process(delta: float) -> void:
	if terrain == null:
		return
	if online:
		_together()
		return
	_boulders(delta)
	_settle()
	# The body is moved by the extension, with the code the server moves players by (crates/terrain/src/body.rs).
	# It asks the terrain itself and not the mesh, so there is ground to stand on before any of it is drawn.
	var state := {"pos": pos, "vel": vel, "on_ground": on_ground, "crouching": crouching, "swimming": swimming,
		"climbing": climbing, "climb_from": climb_from, "climb_to": climb_to, "climb_t": climb_t}
	_moved(terrain.step_body(state, _keys(), yaw, pitch, _rocks_near(), delta), delta)

func _keys() -> int:
	# What is held down, as the extension wants it (`TerrainWorld.net_step`).
	if held_keys >= 0:
		return held_keys
	var keys := 0
	if _active():
		for k: Array in [[KEY_W, 1], [KEY_S, 2], [KEY_A, 4], [KEY_D, 8], [KEY_SPACE, 16]]:
			if Input.is_physical_key_pressed(k[0]):
				keys |= k[1]
	if Input.is_physical_key_pressed(KEY_CTRL):
		keys |= 32
	if Input.is_physical_key_pressed(KEY_SHIFT):
		keys |= 64
	if lamp.visible:
		keys |= 2048
	if online and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and act_wait <= 0.0:
		if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			keys |= 128
		if Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
			keys |= 256
		if Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE):
			keys |= 512
		if Input.is_physical_key_pressed(KEY_Q):
			keys |= 1024
	return keys

func _moved(b: Dictionary, delta: float) -> void:
	# Where the body is now, and what that sounds and feels like.
	pos = b["pos"]
	vel = b["vel"]
	on_ground = b["on_ground"]
	crouching = b["crouching"]
	swimming = b["swimming"]
	climbing = b["climbing"]
	climb_from = b.get("climb_from", climb_from)
	climb_to = b.get("climb_to", climb_to)
	climb_t = b.get("climb_t", 0.0)
	if b["splashed"] > 0.0:
		_play(splash_sound, clampf(-14.0 + b["splashed"] * 1.5, -14.0, -2.0), randf_range(0.9, 1.05))
	if b["climbed"]:
		climbs += 1
		dip_vel = -0.6
		_footstep(-10.0, 0.9)
	if climbing:
		return
	if swimming:
		bob += vel.length() * delta * 0.5
		return
	if settling.size() > 0 and on_ground:
		stride = minf(stride, 0.5) # ground moving underfoot is not a footstep
	if b["landed"] > 3.0:
		# Landed: the knees take it, and it is heard.
		fall_speed = b["landed"]
		dip_vel = -minf(fall_speed * 0.22, 2.2)
		_footstep(clampf(-16.0 + fall_speed, -16.0, -3.0), 0.85)
		stride = 0.0
	if on_ground:
		var pace := Vector2(vel.x, vel.z).length()
		stride += pace * delta
		bob += pace * delta
		# A step every 0.7 units at a walk, lengthening to 1.2 at a run.
		if stride > lerpf(0.7, 1.2, clampf((pace - WALK) / (RUN - WALK), 0.0, 1.0)):
			stride = 0.0
			_footstep(lerpf(-17.0, -8.0, clampf(pace / RUN, 0.0, 1.0)) - (6.0 if crouching else 0.0), 1.0)

# ---- with others ----

func _join() -> void:
	# `-- --join HOST[:PORT] [--server-key HEX]`: the world a voxel-server keeps, with whoever else is in it.
	var args := OS.get_cmdline_user_args()
	var at := args.find("--join")
	if at < 0:
		return
	var server := args[at + 1] if at + 1 < args.size() else "127.0.0.1"
	if not ":" in server:
		server += ":7870"
	var k := args.find("--server-key")
	online = true
	net = {"stage": "waiting", "server": server, "key": args[k + 1] if k >= 0 and k + 1 < args.size() else ""}
	_say_stage()

func _together() -> void:
	# One step of a world the server keeps: it is told what is held down, and says what has come of it.
	if net["stage"] == "waiting":
		# Not until the ground is drawn: the first time, making the shaders can stop the game for a minute, and
		# somebody that long silent is taken to have gone.
		if not queue.is_empty():
			return
		var wrong: String = terrain.join(net["server"], net["key"])
		if wrong != "":
			net = {"stage": "lost", "why": wrong}
			_say_stage()
	if net["stage"] == "lost":
		return
	net = terrain.net_step(_keys(), yaw, pitch, brush, fill_with)
	var changed: Array = net["changed"]
	if changed.size() > 24:
		# All that was done before we came: meshed as the rest is, nearest first.
		for c in changed:
			_want(c)
		_sort_queue()
	elif not changed.is_empty():
		_edited(changed)
	for op: Dictionary in net["ops"]:
		_hear_op(op)
	_say_stage()
	if net["stage"] == "playing":
		_moved(net["body"], 1.0 / 60.0)
		_show_others(net["others"])
	elif net["stage"] == "lost":
		_show_others([])

func _say_stage() -> void:
	match net["stage"]:
		"waiting":
			notice.text = "Drawing the ground..."
		"joining":
			notice.text = "Joining..."
		"loading":
			notice.text = "Fetching what has been dug: %d%%" % int(net["loaded"] * 100.0)
		"lost":
			notice.text = "Not connected: %s.\nStart again to rejoin." % net["why"]
		_:
			notice.text = ""

func _hear_op(op: Dictionary) -> void:
	var far: float = op["at"].distance_to(_eye())
	if far > 40.0:
		return
	var quiet := -far * 0.6
	match int(op["what"]):
		0:
			var under: int = terrain.material_under(op["at"], 4.0)
			_play(dig_sound, -9.0 + quiet, 1.25 if under == 2 else (0.8 if under == 3 else 0.95))
		1:
			_play(fill_sound, -10.0 + quiet, 1.2 if op["material"] == 2 else 0.9)

func _show_others(now: Array) -> void:
	var here := {}
	for o: Dictionary in now:
		var id: int = o["id"]
		here[id] = true
		if not people.has(id):
			people[id] = _make_person(id)
		var who: Node3D = people[id]
		var tall := CROUCH if o["crouching"] else STAND
		who.position = o["pos"]
		who.rotation.y = o["yaw"]
		who.get_node("Body").scale.y = tall / STAND
		who.get_node("Body").position.y = tall * 0.5
		who.get_node("Head").position.y = tall - 0.2
		who.get_node("Head").rotation.x = o["pitch"]
		who.get_node("Name").position.y = tall + 0.35
		who.get_node("Lamp").position.y = tall - 0.1
		who.get_node("Lamp").visible = o["lamp"]
	for id in people.keys():
		if not here.has(id):
			people[id].queue_free()
			people.erase(id)

func _make_person(id: int) -> Node3D:
	# A plain figure for now: a body, a head with a peak to it that shows which way they look, a name and a lamp.
	var who := Node3D.new()
	var coat := StandardMaterial3D.new()
	coat.albedo_color = Color.from_hsv(fmod(id * 0.381 + 0.65, 1.0), 0.42, 0.3)
	coat.roughness = 0.9
	var trunk := MeshInstance3D.new()
	trunk.name = "Body"
	var capsule := CapsuleMesh.new()
	capsule.radius = RADIUS * 0.8
	capsule.height = STAND
	trunk.mesh = capsule
	trunk.material_override = coat
	who.add_child(trunk)
	var head := Node3D.new()
	head.name = "Head"
	var peak := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.34, 0.07, 0.3)
	peak.mesh = box
	peak.position.z = -0.32
	peak.material_override = coat
	head.add_child(peak)
	who.add_child(head)
	var tag := Label3D.new()
	tag.name = "Name"
	tag.text = "Player %d" % id
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.pixel_size = 0.004
	tag.font_size = 48
	tag.outline_size = 10
	who.add_child(tag)
	var light := lamp.duplicate() as OmniLight3D
	light.name = "Lamp"
	light.shadow_enabled = false # one lamp that throws shadows is dear enough
	light.position.z = -0.4
	who.add_child(light)
	for part: Node in [trunk, peak]:
		part.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
	add_child(who)
	return who

# ---- boulders ----

func _make_stone(kind: int) -> ArrayMesh:
	# A ball with flats struck off it, no two sides alike.
	var ball := SphereMesh.new()
	ball.radius = 1.0
	ball.height = 2.0
	ball.radial_segments = 28
	ball.rings = 16
	var arrays := ball.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in verts.size():
		var v := verts[i].normalized()
		var out := 1.06
		for k in 11:
			var face := Vector3(_pick(k, kind * 3 + 1) - 0.5, _pick(k, kind * 3 + 2) - 0.5, _pick(k, kind * 3 + 3) - 0.5).normalized()
			out = minf(out, lerpf(0.80, 0.95, _pick(k, kind + 40)) / maxf(v.dot(face), 0.01))
		verts[i] = v * out
	var made := SurfaceTool.new()
	made.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in arrays[Mesh.ARRAY_INDEX]:
		made.add_vertex(verts[i])
	made.index()
	made.generate_normals()
	return made.commit()

func throw_boulder(at: Vector3, speed: Vector3, r: float) -> Dictionary:
	if boulders.size() >= BOULDERS_MOST:
		var old: Dictionary = boulders.pop_front()
		old["node"].queue_free()
	var node := MeshInstance3D.new()
	node.mesh = stones[randi() % stones.size()]
	node.material_override = rock_material
	node.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC # lit by bounce light, not part of what is gone over for it
	# No two stones the same shape.
	node.scale = Vector3(1.0, randf_range(0.82, 1.0), randf_range(0.88, 1.0)) * r
	add_child(node)
	var b := {"pos": at, "vel": speed, "r": r, "node": node, "still": false}
	boulders.append(b)
	return b

func _boulders(delta: float) -> void:
	for b in boulders:
		if b["still"]:
			continue
		var r: float = b["r"]
		var p: Vector3 = b["pos"]
		var v: Vector3 = b["vel"]
		var touching := false
		var grip := 0.0
		var n := clampi(int(ceil(v.length() * delta / (r * 0.5))), 1, 8)
		for i in n:
			v.y -= GRAVITY * delta / n
			p += v * (delta / n)
			var d: float = terrain.distance(p)
			if d < r:
				var out: Vector3 = terrain.normal(p)
				p += out * (r - d)
				var into := v.dot(out)
				if into < 0.0:
					# Hard knocks are heard, and lose most of their speed; soft ones just roll on.
					if into < -3.0:
						_play(dig_sound, clampf(-22.0 - into, -22.0, -6.0), randf_range(0.55, 0.7))
					v -= out * into * (1.0 + (BOUNCE if into < -1.0 else 0.0))
				touching = true
				grip = maxf(out.y, 0.0)
		if water_over(p - Vector3.UP * r) > 0.0:
			# Water: heard going in, and slow to move through.
			if b.get("dry", true) and v.y < -2.0:
				_play(splash_sound, clampf(-16.0 - v.y * 1.2, -16.0, -3.0), randf_range(0.75, 0.95))
			b["dry"] = false
			v *= maxf(1.0 - 2.4 * delta, 0.0)
		else:
			b["dry"] = true
		if touching:
			# The ground drags on it: a little in proportion to its speed, and a fixed amount that
			# brings it to a stop on anything but a real slope.
			v *= maxf(1.0 - ROLL_LOSS * delta, 0.0)
			v = v.move_toward(Vector3.ZERO, ROLL_GRIP * GRAVITY * grip * delta)
		# The player's body shoves it, and is not walked through.
		var mid := pos + Vector3.UP * clampf(p.y - pos.y, RADIUS, _height() - RADIUS)
		var gap := p - mid
		var reach := r + RADIUS
		if gap.length_squared() < reach * reach and gap.length_squared() > 1e-6:
			var away := gap.normalized()
			p = mid + away * reach
			var closing := (v - vel).dot(away)
			if closing < 0.0:
				v -= away * closing
		if p.y < -40.0:
			v = Vector3.ZERO
			p.y = UP_CHUNKS * terrain.chunk_size()
		var node: MeshInstance3D = b["node"]
		var roll := Vector3(v.x, 0.0, v.z)
		if touching and roll.length() > 0.02:
			node.rotate(Vector3.UP.cross(roll).normalized(), roll.length() * delta / r)
		node.position = p
		b["pos"] = p
		b["vel"] = v
		b["still"] = touching and v.length() < 0.12
	# Stones knock each other apart.
	for i in boulders.size():
		for j in range(i + 1, boulders.size()):
			var a: Dictionary = boulders[i]
			var c: Dictionary = boulders[j]
			if a["still"] and c["still"]:
				continue
			var gap2: Vector3 = c["pos"] - a["pos"]
			var reach2: float = a["r"] + c["r"]
			var far := gap2.length()
			if far < reach2 and far > 1e-4:
				var away2 := gap2 / far
				a["pos"] -= away2 * (reach2 - far) * 0.5
				c["pos"] += away2 * (reach2 - far) * 0.5
				var closing2: float = (c["vel"] - a["vel"]).dot(away2)
				if closing2 < 0.0:
					a["vel"] += away2 * closing2 * 0.5
					c["vel"] -= away2 * closing2 * 0.5
				a["still"] = false
				c["still"] = false

# ---- every frame ----

func _process(delta: float) -> void:
	if terrain == null:
		return
	if Input.is_physical_key_pressed(KEY_COMMA):
		day -= delta * 0.04
		_set_day()
	if Input.is_physical_key_pressed(KEY_PERIOD):
		day += delta * 0.04
		_set_day()
	# The landing dip is a spring: down sharply, back up, settled in a third of a second.
	dip_vel += (-dip * 160.0 - dip_vel * 18.0) * delta
	dip = clampf(dip + dip_vel * delta, -0.5, 0.2)
	_camera()
	_under_water()
	_tools(delta)
	_mesh_some(MESH_MS)
	_tend_jobs()
	_tend_grass(delta)
	_tend_plants(delta)
	_light_air()
	_govern(delta)
	_listen(delta)
	_help_line()

func _camera() -> void:
	var eye := _eye()
	var look := _look()
	if camera_motion and not third_person:
		# The head rises and falls twice a stride and sways once, less the slower the walk.
		var pace := clampf(Vector2(vel.x, vel.z).length() / RUN, 0.0, 1.0) if on_ground else 0.0
		var side := Vector3(cos(yaw), 0.0, -sin(yaw))
		eye += Vector3.UP * (sin(bob * TAU / 0.7) * 0.022 * (0.4 + pace) * minf(pace * 6.0, 1.0) + dip)
		eye += side * cos(bob * PI / 0.7) * 0.014 * minf(pace * 6.0, 1.0)
	if third_person:
		# Behind and a little above, drawn in so it never goes into the rock.
		var back := -look
		var room: float = terrain.raycast(eye, back, 4.5)
		var dist := 4.0 if room < 0.0 else clampf(room - 0.4, 0.2, 4.0)
		camera.position = eye + back * dist
	else:
		camera.position = eye
	camera.look_at(camera.position + look, Vector3.UP)
	body.visible = third_person
	body.scale = Vector3(1.0, _height() / STAND, 1.0)
	body.position = pos + Vector3.UP * (_height() * 0.5)
	lamp.position = eye + look * 0.3 + Vector3.UP * 0.1

func _under_water() -> void:
	# With the eyes under, the world is close, green and dull to the ear.
	var now := water_over(camera.position) > 0.0
	if now == underwater:
		return
	underwater = now
	_air()
	if muffle >= 0:
		AudioServer.set_bus_effect_enabled(AudioServer.get_bus_index("World"), muffle, now)

func _help_line() -> void:
	if not help.visible:
		return
	var hours := int(day * 24.0)
	var company := "player %d, %d here, %d ms there and back\n" % [net["id"], people.size() + 1, roundi(net["round_trip"] * 1000.0 / 60.0)] if online and net["stage"] == "playing" else ""
	var hint := "" if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else "CLICK TO LOOK AROUND AND DIG   (Esc lets the mouse go)\n"
	help.text = company + hint + "%d fps at %d%%   %d triangles   %d blades   %d chunks to mesh   %02d:%02d   brush %.2f   fill %s   %s%s%s%s   %d%% shut in   on %s\nWASD walk  Shift run  Space jump or climb  Ctrl crouch  Left dig  Right fill  Middle smooth  Q flatten  1-4 material  [ ] brush\nB boulder  V view  L lamp  , . time of day  G bounce light  F fog  X eyes adapt  C finish  N camera motion  M sound  R auto resolution  F1 hide" % [
		int(Engine.get_frames_per_second()), roundi(gov_scale * 100.0), total_triangles, blades, queue.size(), hours, int(day * 1440.0) % 60, brush, MATERIALS[fill_with],
		"swimming" if swimming else ("on ground" if on_ground else ("climbing" if climbing else "in the air")),
		"  crouching" if crouching else "",
		"  bounce light off" if not env.sdfgi_enabled else "",
		"  %d boulders" % boulders.size() if not boulders.is_empty() else "",
		int(shut * 100.0), last_step if last_step != "" else "nothing yet"]
