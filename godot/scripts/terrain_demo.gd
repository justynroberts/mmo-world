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
##   W A S D   walk          Shift  run          Space  jump; held at a ledge or a wall, climb it
##   Ctrl      crouch        V      first or third person (the body walks, runs, swims, digs and throws)
##   Left      dig           Right  fill         Middle smooth       Q  flatten
##   1-4       material (grass, soil, rock, sand)                    [ ]  brush size
##   B         throw a boulder                   L      lamp
##   , .       earlier and later in the day      G      bounce light (SDFGI)      F  fog
##   X         eyes adapt to the light           N      camera bob and dip        M  sound      F1  help   F2  credits   F3  as a drawing   F4 or F12  keep a picture
##   C         the cinematic finish on the picture
##   R         automatic resolution, which holds the frame rate (on to begin with)

const ACROSS := 16        # chunks along each side of the ground: 16 units each at 0.5 unit voxels, 256 units
const UP_CHUNKS := 4      # chunks high: 64 units
const SEED := 7
const LAND := 2                   # which way of making the country: `terrain::land::MADE`, to be kept the same as it
const COUNTRY := 16384.0          # how far across the country is
const CHART_SMALL := 176.0        # the corner map, in dots of the screen
const EDIT_MS := 7.0      # how long one change to the ground may spend meshing there and then
const MESH_MS := 6.0      # how long a frame may spend meshing when there is a pile of it to do
const MESH_RUSH := 96     # chunks waiting that make a pile (crossing into a new chunk brings some 56)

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
	# Meadow flowers, tall enough to stand out of the grass. Not a scan: `_make_flower` makes them, a colour to a drift.
	["wildflower", "", 0, 0.034, 0.30, 0.8, 1.3, 0.0, 46.0, false, 0, false],
]
const WILD := 6           # which of PLANTS is the flowers
const FLOWERS := [[Color(0.70, 0.69, 0.64), Color(0.80, 0.58, 0.10), 9, 0.046], [Color(0.86, 0.70, 0.10), Color(0.66, 0.52, 0.08), 5, 0.028], [Color(0.46, 0.32, 0.74), Color(0.30, 0.20, 0.50), 14, 0.036], [Color(0.78, 0.16, 0.12), Color(0.10, 0.08, 0.08), 6, 0.05]] # petals, the middle, how many petals, how long
const FILL := 1.7         # the sky's light without traced bounce light, against 1 with it
const TWILIGHT := 0.4    # the afterglow's light on the land between sunset and moonlight
const FILL_INSIDE := 0.2  # and how much of that is left deep in a cave
const MIST_FILL := 0.3    # how much of it the mist takes
const SHADE_COOL := 0.8   # how bright the cool shade of a low sun is, against the warm bounce of a high one
const BOUNCE_SHARE := 0.4 # how much of it is the sun's colour off the ground and not the sky's
const WEATHER_KINDS := ["clear", "overcast", "rain", "storm", "fallout", "ethereal", "fog", "gale", "sleet", "snow"]
var weather_pick := -1
const DAY_SECS := 1200.0  # a day, as `terrain::weather::DAY` has it
const DAY_BEGAN := 0.722  # the hour the clock starts at: the evening the game opens on
const SOAK_SECS := 25.0   # seconds of hard rain to soak the ground
const DRY_SECS := 150.0   # and of none to dry it
const RAIN_DROPS := 18000
const ROOF_DARK := 0.2    # what is left of it on ground under a roof, seen from anywhere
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
const SLIDE_MS := 5.0     # how long a frame may spend working out ground that slid, to be shown together
const SETTLE_MS := 2.0    # how long a tick may spend on slumping

const MATERIALS := ["grass", "soil", "rock", "sand", "coal", "bronze", "silver", "gold", "diamond", "wood", "brick", "timber", "coin"] # as `terrain::demo::NAMES`
const MATERIAL_KEYS := ["1", "2", "3", "4", "5", "6", "7", "8", "9", "", "0", "-", ""] # the key that takes each in hand to build with
const STEP_SOUND := ["grass", "road", "stone", "road", "stone", "stone", "stone", "stone", "stone", "road", "stone", "road", "stone"] # which recorded footsteps each material uses
const WORTH := [0, 0, 0, 0, 1, 3, 8, 20, 60, 1, 1, 1, 1] # a unit of each in coin, as `terrain::demo::WORTH`
const BAG_COLOURS := [Color(0.36, 0.52, 0.2), Color(0.42, 0.3, 0.2), Color(0.5, 0.5, 0.5), Color(0.82, 0.74, 0.52), Color(0.07, 0.07, 0.08), Color(0.72, 0.45, 0.22), Color(0.82, 0.84, 0.88), Color(1.0, 0.78, 0.25), Color(0.7, 0.92, 1.0), Color(0.62, 0.44, 0.24), Color(0.58, 0.54, 0.46), Color(0.50, 0.36, 0.24), Color(0.92, 0.78, 0.36)]
const ORE_FORMAT := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT # how much of coal, bronze, silver and gold each vertex is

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
var plant_plain: Array = []       # and, for the leafy ones seen a long way, the same with a third of the leaves
const PLANT_NEAR := 18.0          # nearer than this a plant has all its leaves
var plants := {}                  # chunk -> the nodes that hold its plants and rocks
var plants_old := {}              # chunks whose ground has changed since
var planting := {}
var plant_wait := 0.0
var stones_at := {}               # chunk -> [Vector4(where, how wide)] for the rocks that are in the way
var rays: MeshInstance3D          # light streaming past what stands before the sun
var motes: GPUParticles3D         # pollen and dust on the air
var leaf_fall: GPUParticles3D     # leaves coming down in a wood
var finish: ColorRect             # the finish on the picture
var finish_3d: MeshInstance3D     # the same, over the 3D view, where that is cheaper (the Mobile renderer)
var mist_on := true               # the mist's volume may be drawn (F): it is, whenever there is any to see
var lite := false                 # drawn by Godot's Mobile renderer: no volume for the mist, two thirds of the frame's time
var air_lit := 0.0                # how much of the mist's volume there would be, lighting the air, were there one
const HOLLOW_MIST := 2.2         # how much thicker the mist is down in the low ground than the air over it
var hollow_at := -1.0e9           # the level the mist lies under, following the low ground near
var hollow_to := 0.0
var hollow_in := 0.0
var lens: ColorRect               # rain on the glass: a few drops over the picture while out in it
var lens_copy: BackBufferCopy
var lens_wet := 0.0
var lens_run := Vector2(0.0, 1.0) # which way the drops run over the glass, eased
const LENS_MOST := 0.8           # just a little: how wet the glass gets in the heaviest rain

## Out in the rain the glass gets drops on it, a few; under a roof or under ground it dries in a few seconds.
func _lens(delta: float) -> void:
	var out_in_it := float(sky_now["rain"]) * (1.0 - cold) * (1.0 - smoothstep(0.15, 0.5, inside)) * (0.0 if underwater else 1.0)
	# Looking up into it wets it quicker than looking at one's feet.
	out_in_it *= clampf(0.75 + pitch * 0.5, 0.4, 1.3)
	lens_wet = move_toward(lens_wet, minf(out_in_it, 1.0) * LENS_MOST, delta * (0.2 if out_in_it * LENS_MOST > lens_wet else 0.07))
	var on := lens_wet > 0.01
	if lens.visible != on:
		lens.visible = on
		lens_copy.visible = on
	if on:
		# Down the glass when looking level, hardly at all when it is turned up to the sky; and the air of our own
		# going blows them back across it: sideways when running across, up and long-drawn when running ahead.
		var ahead := Vector3(-sin(yaw), 0.0, -cos(yaw))
		var right := Vector3(cos(yaw), 0.0, -sin(yaw))
		var going := Vector3(vel.x, 0.0, vel.z)
		var want := Vector2(-going.dot(right) * 0.22, cos(clampf(pitch, -1.5, 1.5)) * (1.0 if pitch < 0.0 else cos(clampf(pitch, 0.0, 1.5))) - going.dot(ahead) * 0.12)
		lens_run = lens_run.lerp(want, 1.0 - exp(-delta * 2.5))
		var glass := lens.material as ShaderMaterial
		glass.set_shader_parameter("wet", lens_wet)
		glass.set_shader_parameter("run", lens_run)
		glass.set_shader_parameter("stretch", 1.0 + minf(lens_run.length() * 0.55 + going.length() * 0.12, 2.2))

## The picture as it is on the screen, kept in Pictures/mmo-world: F4 or F12.
func _take_picture() -> void:
	var dir := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES).path_join("mmo-world")
	DirAccess.make_dir_recursive_absolute(dir)
	var file := dir.path_join("mmo-world %s.png" % Time.get_datetime_string_from_system().replace(":", ".").replace("T", " "))
	await RenderingServer.frame_post_draw
	var err := get_viewport().get_texture().get_image().save_png(file)
	dig_note = "Picture kept in Pictures/mmo-world" if err == OK else "The picture could not be kept"
	dig_note_for = 3.0
	if err == OK:
		print("picture kept: ", file)

var glass_over: ColorRect         # the sun's flare and what settles on the glass out of the air
var flare_now := 0.0
var flare_clear := 0.0            # how much of the sun the ground lets through, eased
var flare_look := 0.0
var flecks_now := 0.0
var flecks_snow := false
const FLARE := 0.6                # how strong the flare is at its strongest

## The sun's flare when it is looked toward and nothing stands before it; ash on the glass in fallout.
func _glass(delta: float) -> void:
	var out := (1.0 - smoothstep(0.15, 0.5, inside)) * (0.0 if underwater else 1.0)
	# The sun: by day, in front of us, on the screen (fading toward its edges), not behind cloud or a hill.
	var want := 0.0
	var at := Vector2(0.5, 0.3)
	var from := camera.global_position
	if sun_high > 0.02 and out > 0.0 and not camera.is_position_behind(from + sun_way * 1000.0):
		var size := get_viewport().get_visible_rect().size
		at = camera.unproject_position(from + sun_way * 1000.0) / size
		var edge := minf(minf(at.x, 1.0 - at.x), minf(at.y, 1.0 - at.y))
		flare_look -= delta
		if flare_look <= 0.0:
			flare_look = 0.1
			flare_clear = 0.0 if terrain.raycast(from, sun_way, 300.0) >= 0.0 else 1.0
		want = smoothstep(-0.08, 0.12, edge) * pow(1.0 - float(sky_now["cloud"]), 2.0) * (1.0 - float(sky_now["rain"])) * out * flare_clear * smoothstep(0.02, 0.2, sun_high) * FLARE
	flare_now = lerpf(flare_now, want, 1.0 - exp(-delta * 7.0))
	# Ash settles on the glass out of a fallout sky.
	# or flakes out of a snowy one, soft and white, melting.
	var ash := float(sky_now["fallout"]) * out
	var flaked := snowing * out * 0.8
	flecks_snow = flaked > ash if absf(flaked - ash) > 0.02 else flecks_snow
	flecks_now = move_toward(flecks_now, maxf(ash, flaked), delta * 0.1)
	var on := flare_now > 0.004 or flecks_now > 0.01
	glass_over.visible = on
	if not on:
		return
	var laid := glass_over.material as ShaderMaterial
	laid.set_shader_parameter("sun_at", at)
	laid.set_shader_parameter("flare", flare_now)
	laid.set_shader_parameter("flare_colour", sun_colour)
	laid.set_shader_parameter("flecks", flecks_now)
	laid.set_shader_parameter("fleck_colour", Color(0.88, 0.91, 0.96) if flecks_snow else Color(0.1, 0.11, 0.09))
	laid.set_shader_parameter("fleck_soft", 0.85 if flecks_snow else 0.25)
	laid.set_shader_parameter("fleck_size", 1.5 if flecks_snow else 1.0)

var toon: ColorRect               # the picture as a drawing, for fun: F3
var toon_copy: BackBufferCopy
var mist_low := 0.0               # how thick the mist lies in the hollows, for the renderer that has no volume to put it in
var air_clear := 0.0              # how far the mist's volume has given way to plain haze, 1 when it can be put away
var sun_high := 0.0               # how high the sun stands, 1 overhead, below 0 at night
var glare := 0.0                  # how much the low sun makes of them: most near either end of the day

var governed := true              # resolution follows the frame rate
var gov_scale := 1.0
var gov_worst := 0.0
var gov_settle := 0.0
var gov_dots := 0.0               # how many dots the window had when the governor last set its start
var gov_t := 0.0
var gov_n := 0
var gov_wait := 0.0               # seconds of running well still wanted before a step up
var gov_cap := 1.0                # no higher than this until gov_cap_for runs out
var gov_cap_for := 0.0
var gov_hold := 60.0              # how long a size that proved too much is kept away from: longer each time it proves so again
var gov_up_ago := 1000.0          # seconds since it last went up a step
var gov_top := 1.0                # the most of the window worth drawing on the screen it is on
const CLEAN_FOR := 180.0 # with the sync on, a bigger size is tried only after this long with no beat missed: every try that fails is seen, and five runs settled where they began
const STEADY_STEP := 0.04
var gov_late_t := 0.0
var gov_late_n := 0
var gov_late := 0
var gov_late_was := 0.0           # the share of frames late before a step down for steadiness
var gov_steady := 0               # 0 watching for late frames, 1 a step down on trial, -1 this screen misses beats by itself
var gov_unseen := 0               # seconds the picture was not being shown, to report
var blades := 0

var pos := Vector3.ZERO
var vel := Vector3.ZERO
var yaw := -PI / 2.0
var pitch := 0.0
var on_ground := false
var crouching := false
var third_person := false
var brush := 1.5
## Going about, or working the ground: only in build mode is the pick in hand and the ground changed by a
## click. What the left button then does is the tool chosen (Q, Z and E choose; again for digging).
var building := false
enum {DIG, LAY, FLATTEN, SMOOTH}
var using := DIG
## What is along the bottom in build mode, one of them in hand: a tool, or something to build with. A number
## takes one up, and the left button uses it; the right button always digs, so what is laid wrong is taken out.
## Each: its name, the tool, what is laid (or -1), and the texture it is shown by.
const SLOTS := [["Pick", DIG, -1, ""], ["Brick", LAY, 10, "brick"], ["Timber", LAY, 11, "timber"], ["Soil", LAY, 1, "soil"],
	["Rock", LAY, 2, "rock"], ["Sand", LAY, 3, "sand"], ["Flatten", FLATTEN, -1, ""], ["Smooth", SMOOTH, -1, ""]]
var slot := 0

func _take(which: int) -> void:
	if which < 0 or which >= SLOTS.size():
		return
	slot = which
	using = SLOTS[which][1]
	if SLOTS[which][2] >= 0:
		fill_with = SLOTS[which][2]
var fill_with := 1
var act_wait := 0.0
var dig_at := Vector3.INF # the spot being worked at, and how much of the work on it is done
var dig_done := 0.0
var country := false              # `-- --country`: the sixteen kilometre country, held only round the player
const RING := 12                  # columns of chunks held each way round them: 192 units
var stream_wait := 0.0
var first_ground := {}
var low_mist: FogVolume
const FAR_LEAST := 128.0          # the far country's finest squares, in units a side
const FAR_CELLS := 32             # and how many cells each square is across, whatever its size
var far_material: ShaderMaterial
var far_tiles := {}               # Vector3i(size, x, z in sizes) -> MeshInstance3D
var far_wanted := {}
var far_wait := 0.0
const MADE_COLOURS := [Color(0.50, 0.48, 0.44), Color(0.80, 0.52, 0.26), Color(0.80, 0.52, 0.26)]
const KEEP := "user://country.save" # what was dug, where the player is and what they carry (`-- --fresh`: neither read nor written)
var keep_wait := 60.0
var kept := {}
var trees: TerrainTrees            # the country's woods
var chopped := {}                 # a tree's number -> the blows it has had
var chop_sounds: Array = []
var fall_sound: AudioStream
var waters := {}                  # column (Vector2i) -> the MeshInstance3D of its lakes and rivers
var dig_note := ""
var dig_note_for := 0.0
var always_active := false       # keys count without the mouse taken: for tools/check_terrain.gd
var me_name := ""                 # what the player is called and looks like, as chosen on the first screen
var me_look := PackedByteArray()  # (`voxel_start.gd`; `TerrainFigure.CHOICES`)
var me_wants := {}                # what they would wear, choice by choice: worn as far as it is theirs (`_dress`)
var me_under := {}                # the newcomer's clothes under it, back on when a thing come by is taken off
var me_chose := false             # whether they chose it on the first screen (a game started without is nobody's)
var owned := -1                   # the things to wear that are theirs, as last seen (`terrain.owns`)
var emote_page := 0 # which page of `TerrainFigure.EMOTES` H has put up (0: none): the next number is one of it

func _emote_note() -> void:
	var names: Array = []
	for k in range((emote_page - 1) * 9, mini(emote_page * 9, TerrainFigure.EMOTES.size())):
		names.append("%d %s" % [k % 9 + 1, TerrainFigure.EMOTES[k][0]])
	dig_note = "   ".join(names) + "   (H: more)" if emote_page > 0 else ""
	dig_note_for = 8.0 if emote_page > 0 else 0.0

var wardrobe := 0                 # which page of the clothes is up (0: none)
const WARDROBE_ROWS := 9
var join_asked := ""            # set before it enters the tree: a server to join, as the start screen gives it
var square_asked := false        # set before it enters the tree: the old 256 m square in place of the country
var hands_off := false           # the real mouse and its buttons are not listened to: for scripts that must not be spoilt by someone at the machine

var scaling := false              # going up a face hand over hand (Space held, walking into it)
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
var body: TerrainFigure
var lamp: OmniLight3D
var lamp_fill: OmniLight3D
var env: Environment
var help: Label
var frame_began := 0              # when this frame's script began (`_spare`)
var frame_no := 0
var credits: Control              # who made what is seen and heard: F2
var hud: TerrainHud
var land_kinds: ImageTexture      # the country's kinds of ground from above: heath on the moor
var chart: TerrainMap             # the map, over the whole screen: M
var chart_small: TerrainMap       # and the corner of the screen it is always in
var chart_held := false           # the mouse was taken when the map was opened, and is taken again when it shuts
var health := 100.0               # ours alone, or as the server says in a world it keeps
var stamina := 100.0              # wind for running: it goes with Shift held and comes back at rest
var breath := 100.0               # air, with the head under water
var hurt := 0.0                   # just hurt, for the picture's edges
var unhurt_for := 0.0             # seconds since anything did harm: health mends after a while of it
var fallen := 0.0                 # seconds since falling for good, while the picture is dark; 0 on our feet
var falls := 0                    # how many times
var start_pos := Vector3.ZERO     # where the game starts, and where the fallen wake
const FALL_HARMS := 9.5           # landing faster than this hurts (a drop of about 4.6 units)
const BREATH_SECS := 22.0         # how long a breath lasts

var made := PackedInt32Array()    # what has been made, a count for each of `made_names`
var made_names := PackedStringArray()
var chat_box: LineEdit                # where what is said is typed (Enter), in a joined world
var typing := false
var skill_was: Array = []            # the skills as they last were, to tell when one is the better
var made_lasts := PackedInt32Array() # how many blows a new one of each is good for
var know_wait := 0.0
var chop_key := false             # a blow at a tree goes to the server this step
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
var life: Node3D                  # butterflies and birds (`terrain_life.gd`)
var crickets: AudioStreamPlayer   # the night: crickets and an owl
var lapping: AudioStreamPlayer    # water on a shore near by
var running: AudioStreamPlayer    # and a river's
var river_near := 0.0
var water_near := 0.0             # how near water is, 1 at its edge, and how loud that water is
var water_loud := 0.0
var dig_sound: AudioStream
var fill_sound: AudioStream
var stride := 0.0
var steps_taken := 0
var last_step := ""
var plant_turn := false
var settle_next := 0              # whose turn it is among `settling`
var surfaces := {}                 # chunk -> its mesh as last made, until its coarser versions are made from it
var spent := {}                   # microseconds by part of the game (`_took`)
var warm: Node3D                  # one of everything, drawn as the game starts (`_warm`)
var warm_for := 0
var warm_lamp := false
var haze_out := Color.BLACK       # the haze's colour out of doors (`_air`), for `_fill` to darken under ground
var gov_clean := 0.0              # seconds since a frame last missed the screen's beat
var gov_trial := 0                # frames left of watching a step up taken with the sync on
var gov_trial_late := 0
var lamp_by_hand := false         # L was pressed where they now stand: it is theirs to work until they come out or go in
var lamp_in := false              # whether they were under ground when last looked at
var clock := 0.0                  # seconds on the weather's clock: our own alone, the server's in its world
var water_rough := 0.3
var sky_now := {"cloud": 0.0, "rain": 0.0, "wind": 0.3, "mist": 0.0, "fallout": 0.0, "ether": 0.0, "cold": 0.0} # the air as it is shown, easing to what it is
var sky_set: Array = []           # what the sky's picture was last made with
var sky_day := -1.0               # and the hour it was last made for
var day_runs := true              # the hours go by of themselves (K stops them)
var day_last := -1.0              # the hour as the clock last left it: anything else is somebody's doing
var day_shift := 0.0              # how far the hour has been put on or back from the clock's
var moon := 0.5                   # the moon's round: 0 new, 0.5 full
var moon_shift := 0.0
var moon_way := Vector3.DOWN      # where the moon is
var sun_way := Vector3.UP         # and the sun, whichever of them the lamp is
var by_moon := false              # the lamp is the moon's
var settled := 0.0                # how much of fallout's dust lies on the ground
var flakes: GPUParticles3D        # fallout's ash coming down, the ethereal's motes going up
var geiger: AudioStreamPlayer
var bowls: AudioStreamPlayer
var storming := false
var wetness := 0.0                # how wet the ground has got
var sun_energy := 0.0             # the sun's light and colour for the hour, before the weather
var sun_colour := Color.WHITE
var day_light := 1.0
var rain: GPUParticles3D
var blown: GPUParticles3D         # leaves and grass carried on a gale
var snow_look := 0.0
var snow_lies := 0.0              # how much snow has fallen down here these last minutes
var snow_line_now := 190.0        # how high the ground must be for snow to lie, now
var snow: GPUParticles3D          # what rain is above the snow line
const SNOW_LINE := 190.0          # how high the ground must be for it
var cold := 0.0
var snowing := 0.0
var splashes: GPUParticles3D
var rain_roof: GPUParticlesCollisionHeightField3D
var rain_sound: AudioStreamPlayer
var downpour: AudioStreamPlayer
var thunder_near: Array = []
var thunder_far: Array = []
var thunders: Array[AudioStreamPlayer] = []
var struck_second := -1           # the last second looked at for lightning
var strikes_due: Array = []       # strokes to come: {when, bearing, far}
var claps_due: Array = []         # and their thunder: {when, far}
var flash_from := -10.0           # when the last stroke was, on the clock
var flash_much := 0.0
var flash_way := Vector3.UP
var flashing := false
var bolt: MeshInstance3D
var strikes_seen := 0
var inside := 0.0                 # `shut`, eased, for the light
var shut := 0.0                   # how shut in the listener is, 0 open air to 1 deep in a cave
var listen_wait := 0.0

func _ready() -> void:
	if not ClassDB.class_exists("TerrainWorld"):
		push_error("TerrainWorld is missing: build the extension with scripts/build_godot.sh")
		get_tree().quit(1)
		return
	# It starts drawn at about as many dots as this machine holds at 60 and sharpened up; the governor takes
	# it up from there if there is room.
	lite = RenderingServer.get_current_rendering_method() == "mobile"
	_draw_at(_gov_start())
	# Random dots for the ground's shader to read its noise from (`terrain_pbr.gdshader` `noise`).
	var dots_rng := RandomNumberGenerator.new()
	dots_rng.seed = 4242
	var random := PackedByteArray()
	random.resize(256 * 256)
	for i in random.size():
		random[i] = dots_rng.randi() & 255
	noise_map = ImageTexture.create_from_image(Image.create_from_data(256, 256, false, Image.FORMAT_R8, random))
	RenderingServer.global_shader_parameter_set("noise_map", noise_map)
	get_viewport().mesh_lod_threshold = 2.0 # coarser ground and rocks a little sooner than the engine would
	terrain = ClassDB.instantiate("TerrainWorld")
	terrain.reset(0.5)
	var t0 := Time.get_ticks_msec()
	# The country is the game; the 256 m square it began as is `--square`, and what the tools that measure it ask for.
	country = not (square_asked or "--square" in OS.get_cmdline_user_args())
	if country:
		terrain.country(SEED)
		pos = terrain.country_start()
		trees = TerrainTrees.new()
		trees.chunk = float(terrain.chunk_size())
		add_child(trees)
		_stand_trader()
		if join_asked == "" and not "--join" in OS.get_cmdline_user_args():
			_take_up() # a country of our own; one a server keeps is as the server has it
		first_ground = terrain.stream(pos, RING, true)
	else:
		terrain.fill_demo(ACROSS, UP_CHUNKS, SEED)
	print("ground made in %d ms, %d chunks hold a surface" % [Time.get_ticks_msec() - t0, terrain.dense_chunks()])

	material = ShaderMaterial.new()
	# Photographed texture sets if the project has them, plain colours if not.
	textured = ResourceLoader.exists(TEXTURES + "grass_colour.jpg")
	if textured:
		material.shader = load("res://scripts/terrain_pbr.gdshader")
		for kind in ["grass", "soil", "rock", "sand", "stones", "brick", "timber", "litter"]:
			for map in ["colour", "normal", "orh"]:
				material.set_shader_parameter("%s_%s" % [kind, map], load("%s%s_%s.jpg" % [TEXTURES, kind, map]))
	else:
		material.shader = load("res://scripts/terrain_demo.gdshader")
	grass_material = ShaderMaterial.new()
	grass_material.shader = load("res://scripts/terrain_grass.gdshader")
	tufts = [_make_tuft(22, 3), _make_tuft(9, 2), _make_tuft(5, 1)] # blades are wide enough now that fewer make the same meadow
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
	_make_weather()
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
	if country:
		pos = terrain.country_start()
		pos.y = _ground_at(pos.x, pos.z) + 0.2
	start_pos = pos
	if kept.has("pos"):
		# Where they were when they left off, if the ground is still under them.
		pos = kept["pos"]
		yaw = kept["yaw"]
		pitch = kept["pitch"]
		health = kept["health"]
		day = kept["day"]
		clock = kept["clock"]
		terrain.bag_set(kept["bag"])
		# A save from before tools wore holds a count of each, not the blows left in it: those are new tools.
		terrain.kit_set(kept.get("kit", PackedByteArray()), not kept.get("wears", false))
		_set_day()

	# Every chunk with ground in it, and the ones just below and west and north of them, which carry
	# the surface along the faces they share.
	for c in first_ground.get("mesh", []):
		_want(c)
	for one: Dictionary in first_ground.get("waters", []):
		_water_sheet(one)
	for one: Dictionary in first_ground.get("trees", []):
		trees.add(one)
	for c in ([] if country else terrain.chunks()):
		for dx in [-1, 0]:
			for dy in [-1, 0]:
				for dz in [-1, 0]:
					_want(c + Vector3i(dx, dy, dz))
	_sort_queue()
	_warm()
	_join()

func _warm() -> void:
	# Everything the game will ever draw, drawn once now, small, in front of the camera, while the ground is still
	# being made. The card works out how to draw each kind of thing the first time it sees it, which is a frame of
	# 50 to 200 ms; left to happen as each plant, stone, person and the lamp first came into view, that was eighty
	# slow frames spread over the first half minute of play. Each as it will be drawn: plants and grass in their
	# crowds, casting the shadows they will cast, and the lamp lit over them so its shadows are worked out too.
	warm = Node3D.new()
	add_child(warm)
	var crowd := func(mesh: Mesh, skin: Material, shadow: bool, colours: bool) -> void:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = colours
		mm.mesh = mesh
		mm.instance_count = 1
		mm.set_instance_transform(0, Transform3D.IDENTITY)
		var g := MultiMeshInstance3D.new()
		g.multimesh = mm
		g.material_override = skin
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		g.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		warm.add_child(g)
	for k in PLANTS.size():
		for mesh: Mesh in plant_kinds[k]:
			crowd.call(mesh, null, PLANTS[k][9], false)
	for tuft: Mesh in tufts:
		crowd.call(tuft, grass_material, false, true)
	for stone: Mesh in stones:
		var one := MeshInstance3D.new()
		one.mesh = stone
		one.material_override = rock_material
		one.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		warm.add_child(one)
	_make_person(0).reparent(warm)
	warm.scale = Vector3.ONE * 0.003 # too small to be seen, and drawn all the same
	warm_lamp = lamp.visible
	lamp.visible = true
	lamp.light_energy *= 0.01 # lit, and not seen
	warm_for = 45

func _warmed() -> void:
	if warm == null:
		return
	# Kept in view, a little below where the eye looks, until the ground is made and a few frames more.
	warm.position = _eye() + _look() * 1.2 - Vector3.UP * 0.5
	if queue.is_empty():
		warm_for -= 1
	if warm_for <= 0:
		lamp.visible = warm_lamp
		lamp.light_energy *= 100.0
		warm.queue_free()
		warm = null

# ---- the sky and the light ----

func _make_sky() -> void:
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 150.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_split_1 = 0.16
	sun.directional_shadow_blend_splits = true
	if RenderingServer.get_current_rendering_method() == "mobile":
		# Half a millisecond at 1920x1080 under this renderer: the near and far shadows are not run into one
		# another. (Softening their edges with fewer looks at the shadow's picture saved as much again and
		# showed: the edges came out in dots.)
		sun.directional_shadow_blend_splits = false
	RenderingServer.directional_shadow_atlas_set_size(2048, true) # 3072 cost 0.6 ms more a frame for edges the blur hides
	# Softened with the fewest readings: the next up cost 0.3 ms a frame at 1920x1080 for edges not to be told apart.
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW)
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
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL # the hours go by: its light is made again a little a frame
	# Made again at half the size it comes at: at 256 the remaking was 1.2 ms of every frame at 1920x1080, at 128
	# nothing that can be measured, and what it lights (the shade's colour, the gleam on ore) looks the same.
	sky.radiance_size = Sky.RADIANCE_SIZE_128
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
	lite = RenderingServer.get_current_rendering_method() == "mobile"
	env.set("tonemap_agx_contrast", 1.45)
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.2
	env.adjustment_color_correction = _grade()
	# Traced bounce light (SDFGI) is off unless asked for with G: each time it moves on with the player it costs a
	# frame of 30 to 50 ms, whatever is in it, which is a stutter every couple of strides at a run, and 3 ms a frame
	# besides. In its place `_fill` lifts the sky's light to what the bounce added, and the ground's shader and
	# `shut` keep it out from under a roof.
	env.sdfgi_enabled = false
	env.sdfgi_use_occlusion = true
	env.sdfgi_min_cell_size = 0.8 # half this size meant twice the slow frames on the move
	env.sdfgi_energy = 0.6 # shade stays shade
	env.sdfgi_cascades = 3 # reaches about 200 units each way, most of this ground
	RenderingServer.gi_set_use_half_resolution(true) # bounce light is soft: half size costs a third and looks the same
	RenderingServer.environment_set_sdfgi_ray_count(RenderingServer.ENV_SDFGI_RAY_COUNT_8)
	# 56 across cost 0.4 ms more and looked the same; 40 deep instead of the usual 64 saves a millisecond of three,
	# and mist has no edges for the coarser steps to show in.
	RenderingServer.environment_set_volumetric_fog_volume_size(44, 40)
	# No screen-space occlusion: at its cheapest it was 2 ms of a full-screen frame, and with it off the picture is
	# the same. The ground's own pictures, the blades' own shading and `roof_dark` already do what it did.
	env.ssao_enabled = false
	env.ssil_enabled = false # screen-space bounce costs as much as SDFGI did and adds little here
	# Two kinds of air: haze over distance, and mist in the hollows (`terrain_mist.gdshader`) that takes the sun's
	# light and the shadows across it.
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.0005
	env.volumetric_fog_anisotropy = 0.55
	env.volumetric_fog_length = 170.0
	env.volumetric_fog_detail_spread = 2.2
	env.volumetric_fog_ambient_inject = 0.12
	env.fog_sun_scatter = 0.25
	env.fog_aerial_perspective = 0.0 if lite else 0.35
	env.fog_sky_affect = 0.0
	mist = ShaderMaterial.new()
	mist.shader = load("res://scripts/terrain_mist.gdshader")
	var low := FogVolume.new()
	low.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
	var across: float = ACROSS * terrain.chunk_size()
	low.size = Vector3(across * 1.5, 60.0, across * 1.5)
	low.position = Vector3(across * 0.5, 30.0, across * 0.5)
	low.material = mist
	low_mist = low
	if country:
		low.position = Vector3(pos.x, terrain.sea_level() + 30.0, pos.z)
	add_child(low)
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
	sun_energy = clampf(height * 14.0, 0.0, 1.0) * 3.4
	var low := smoothstep(0.02, 0.6, height)
	sun_colour = Color(1.0, 0.60, 0.33).lerp(Color(1.0, 0.95, 0.86), pow(low, 0.55))
	sun_way = Basis.from_euler(Vector3(-turn, deg_to_rad(-48.0), 0.0)).z
	# The moon goes round behind the sun by as much as she has waxed: opposite it when full, so up all night.
	var moon_turn := turn - moon * TAU
	var moon_height := sin(moon_turn)
	var moon_tilt := Vector3(-moon_turn, deg_to_rad(-24.0), 0.0)
	moon_way = Basis.from_euler(moon_tilt).z
	var moon_lit := (0.5 - 0.5 * cos(moon * TAU)) * clampf(moon_height * 5.0, 0.0, 1.0)
	# One lamp throws shadows: the sun's while it is up, the moon's after.
	by_moon = sun_energy <= 0.0 and moon_lit > 0.01
	if lantern != null:
		lantern.light_energy = 1.6 * (1.0 - smoothstep(0.04, 0.22, height))
		lantern.visible = lantern.light_energy > 0.01
	if by_moon:
		sun_energy = MOONLIGHT * moon_lit
		sun_colour = Color(0.60, 0.72, 1.0)
	sun.rotation = moon_tilt if by_moon else Vector3(-turn, deg_to_rad(-48.0), 0.0)
	_sun_out()
	# The sky and the air take their colours from the same height. A moonlit night is not a black one.
	var shade := smoothstep(0.35, 1.0, float(sky_now["cloud"]))
	var light := maxf(clampf(height * 2.5 + 0.6, 0.03, 1.0), 0.03 + 0.05 * moon_lit * (1.0 - shade))
	# The sky's picture, and with it the light the sky gives, is made again only when the hour has moved enough
	# to see, or the weather has (`_weather`).
	if absf(fposmod(day - sky_day + 0.5, 1.0) - 0.5) > 0.001 or sky_day < 0.0:
		sky_day = day
		for sees_sky: ShaderMaterial in [sky_air, water_material]:
			sees_sky.set_shader_parameter("height", height)
			sees_sky.set_shader_parameter("light", light)
			sees_sky.set_shader_parameter("toward", sun_way)
			sees_sky.set_shader_parameter("moon", moon_way)
			sees_sky.set_shader_parameter("moon_phase", moon)
			sees_sky.set_shader_parameter("photo", smoothstep(0.0, 0.05, height) * (1.0 - smoothstep(0.34, 0.6, height)) if photo_sky else 0.0)
	sun_high = height
	glare = smoothstep(0.0, 0.06, height) * lerpf(1.0, 0.12, smoothstep(0.2, 0.7, height))
	for lit: ShaderMaterial in [rays.material_override, motes.material_override]:
		lit.set_shader_parameter("toward", sun_way)
	day_light = light
	# Mist gathers toward either end of the day and burns off by the middle of it; rain and still air after it
	# bring more. Strange weather has air of its own colour, with a light in it.
	var fallout: float = sky_now["fallout"]
	var ether: float = sky_now["ether"]
	env.volumetric_fog_albedo = Color(0.95, 0.90, 0.86).lerp(Color(0.74, 0.85, 0.44), fallout).lerp(Color(0.66, 0.80, 1.0), ether)
	env.volumetric_fog_emission = Color(0.20, 0.42, 0.04) * fallout * 0.16 + Color(0.08, 0.26, 0.36) * ether * 0.12
	var grey := smoothstep(0.4, 1.0, float(sky_now["cloud"]))
	haze = (Color(0.78, 0.56, 0.42).lerp(Color(0.62, 0.72, 0.84), low)).lerp(Color(0.56, 0.59, 0.62) * lerpf(1.0, 0.6, float(sky_now["rain"])), grey) * light
	haze = haze.lerp(Color(0.46, 0.56, 0.22) * (0.2 + light * 0.8), fallout * 0.8) + Color(0.02, 0.06, 0.08) * ether
	# It is gone altogether by the time the sun is high, when the volume it is drawn in is put away (`_light_air`).
	var strange_air: float = float(sky_now["mist"]) * 4.0 + float(sky_now["rain"]) * 1.5 + fallout * 3.0 + ether * 2.0
	# In the clear air of the middle of a fair day (a fair day has a little mist in it too) the mist's volume is
	# given up, little by little as the sun climbs, and plain haze over distance takes its place: `_light_air`
	# puts the volume away once nothing is left in it.
	var thick_air: float = float(sky_now["rain"]) + float(sky_now["mist"]) + fallout + ether
	air_clear = smoothstep(0.42, 0.6, height) * (1.0 - smoothstep(0.2, 0.35, thick_air))
	mist_low = lerpf(0.013, 0.0, smoothstep(0.1, 0.58, height)) * (1.0 + strange_air) + 0.003 * strange_air
	mist.set_shader_parameter("thickness", mist_low * (1.0 - air_clear))
	air_lit = 1.0 - air_clear
	if lite:
		air_clear = 1.0 # no volume: all of it is plain haze, and the hollows' mist is haze that thickens downward
	_air()

func _sun_out() -> void:
	# The sun for the hour, as much of it as the cloud lets through.
	var shade := smoothstep(0.35, 1.0, float(sky_now["cloud"])) * (0.80 + 0.16 * float(sky_now["rain"]))
	sun.light_energy = sun_energy * (1.0 - shade)
	# Clouds' shadows go over the land when there are clouds with sky between them and a sun to be cut off:
	# fewer on a fair day (whose sky has cloud in it all the same), none under an overcast one (all of that is
	# one shadow already), none at night.
	var broken := lerpf(0.65, 1.0, smoothstep(0.03, 0.35, float(sky_now["cloud"]))) * (1.0 - shade)
	RenderingServer.global_shader_parameter_set("cloud_shade", CLOUD_SHADE * broken * smoothstep(0.3, 1.5, sun.light_energy) * (1.0 if sun.visible else 0.0))
	sun.light_color = sun_colour.lerp(Color(0.86, 0.88, 0.92), shade * 0.8).lerp(Color(0.80, 1.0, 0.55), float(sky_now["fallout"]) * 0.5).lerp(Color(0.66, 0.86, 1.0), float(sky_now["ether"]) * 0.5)
	sun.visible = sun.light_energy > 0.0

const LOW_MIST := 0.14
const HAZE_BLUE := 0.32
const HAZE_NIGHT := 1.7
const HAZE_UNDER := 0.1  # under ground the air has no sky in it: down a tunnel the haze was a blue murk, brighter than the rock
const LOW_SUN_SKY := 0.85 # at a low sun far land takes this much of the sky behind it (0.4 ms, so not all day): peach hills under a grey-blue sky were cardboard
const FAR_HAZE := 0.0009 # the air between here and the far shore: what gives a view its depth

func _air() -> void:
	# Under water the world is close and green; out of it, far things go to the colour of the sky behind them.
	env.fog_enabled = underwater or mist_on
	env.fog_light_color = Color(0.05, 0.16, 0.15) if underwater else haze
	if lite and not underwater:
		# The haze took a third of its colour from the sky behind each dot, looked up dot by dot: 0.4 ms a
		# frame. Under this renderer it is given the sky's blue here instead, by how high the sun stands.
		var grey := smoothstep(0.4, 1.0, float(sky_now["cloud"]))
		env.fog_light_color = haze.lerp(Color(0.40, 0.58, 0.90) * day_light, HAZE_BLUE * smoothstep(0.15, 0.55, sun_high) * (1.0 - grey))
		# And at night, the lifted night sky's share of light (`EYE_OPENS`), or far trees go darker than they were.
		env.fog_light_color *= lerpf(HAZE_NIGHT, 1.0, smoothstep(-0.05, 0.08, sun_high))
		haze_out = env.fog_light_color
		env.fog_light_color *= lerpf(1.0, HAZE_UNDER, inside)
		env.fog_aerial_perspective = LOW_SUN_SKY * (1.0 - smoothstep(0.15, 0.4, sun_high)) * smoothstep(-0.1, 0.0, sun_high)
	env.fog_density = 0.14 if underwater else (0.00022 if country else 0.0008) + float(sky_now["rain"]) * 0.0035 + float(sky_now["mist"]) * 0.002 + smoothstep(0.6, 1.0, float(sky_now["mist"])) * 0.05 + snowing * 0.006
	# Fog (and thick snow) takes the sky too, and is grey, not the blue of distance.
	var fogged := 0.0 if underwater else maxf(smoothstep(0.6, 1.0, float(sky_now["mist"])), snowing * 0.5)
	env.fog_sky_affect = fogged * 0.92
	env.fog_light_color = env.fog_light_color.lerp(Color(0.62, 0.64, 0.66) * clampf(day_light, 0.04, 1.0), fogged * 0.85)
	env.volumetric_fog_density = 0.0005 + float(sky_now["rain"]) * 0.004 + float(sky_now["mist"]) * 0.003 + float(sky_now["fallout"]) * 0.006 + float(sky_now["ether"]) * 0.0015
	if not underwater:
		env.fog_density += env.volumetric_fog_density * air_clear * 0.3
		env.volumetric_fog_density *= 1.0 - air_clear
	if lite and not underwater:
		# What the volume did with light, plain haze must do with colour: thicker while the mist lies, and
		# bright toward the sun.
		env.fog_density += mist_low * LOW_MIST + FAR_HAZE
		env.fog_sun_scatter = 0.25 + minf(mist_low * 30.0, 0.5)
	# Mist lies in the low ground about at dawn, and a little at dusk: thick under the level of the lowest ground
	# near, thinning upward, so a rise stands out of it and a hollow is full.
	if country and not underwater and terrain != null:
		hollow_in -= get_process_delta_time()
		if hollow_in <= 0.0:
			hollow_in = 1.5
			var low := pos.y
			for k in 12:
				var a := k * TAU / 12.0
				var far := 35.0 if k % 2 == 0 else 80.0
				low = minf(low, maxf(terrain.land_height(pos.x + cos(a) * far, pos.z + sin(a) * far), terrain.water_level(pos.x + cos(a) * far, pos.z + sin(a) * far)))
			hollow_to = low + 0.9
			if hollow_at < -1.0e8:
				hollow_at = hollow_to
		hollow_at = lerpf(hollow_at, hollow_to, 1.0 - exp(-get_process_delta_time() * 0.25))
		var morning := 1.0 if day < 0.5 else 0.35
		var lies := mist_low * morning * (1.0 - float(sky_now["rain"])) * (1.0 - smoothstep(0.3, 0.7, float(sky_now["wind"]))) * (1.0 - inside)
		env.fog_height = hollow_at
		env.fog_height_density = lies * HOLLOW_MIST
	else:
		env.fog_height_density = 0.0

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
	# Leaves coming down wherever trees stand over the player: a few in still air, many in a wind.
	leaf_fall = GPUParticles3D.new()
	leaf_fall.amount = 220
	leaf_fall.lifetime = 11.0
	leaf_fall.preprocess = 11.0
	leaf_fall.randomness = 1.0
	leaf_fall.visibility_aabb = AABB(Vector3(-32.0, -16.0, -32.0), Vector3(64.0, 32.0, 64.0))
	leaf_fall.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	leaf_fall.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var falling := ShaderMaterial.new()
	falling.shader = load("res://scripts/terrain_leaffall.gdshader")
	leaf_fall.process_material = falling
	var one_leaf := QuadMesh.new()
	var leafy := ShaderMaterial.new()
	leafy.shader = load("res://scripts/terrain_leaffall_leaf.gdshader")
	one_leaf.material = leafy
	leaf_fall.draw_pass_1 = one_leaf
	add_child(leaf_fall)
	life = load("res://scripts/terrain_life.gd").new()
	add_child(life)
	# The finish, under the words on the screen.
	var layer := CanvasLayer.new()
	layer.layer = 0
	add_child(layer)
	# For fun (F3): the picture as a drawing, under the finish, which is then given the drawing to read.
	toon = ColorRect.new()
	toon.set_anchors_preset(Control.PRESET_FULL_RECT)
	toon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var drawn := ShaderMaterial.new()
	drawn.shader = load("res://scripts/terrain_toon.gdshader")
	toon.material = drawn
	toon.visible = false
	layer.add_child(toon)
	toon_copy = BackBufferCopy.new()
	toon_copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	toon_copy.visible = false
	layer.add_child(toon_copy)
	finish = ColorRect.new()
	finish.set_anchors_preset(Control.PRESET_FULL_RECT)
	finish.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var grade := ShaderMaterial.new()
	grade.shader = load("res://scripts/terrain_finish.gdshader")
	finish.material = grade
	layer.add_child(finish)
	# Rain on the glass, over all of it (`_lens`).
	lens_copy = BackBufferCopy.new()
	lens_copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	lens_copy.visible = false
	layer.add_child(lens_copy)
	lens = ColorRect.new()
	lens.set_anchors_preset(Control.PRESET_FULL_RECT)
	lens.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var glass := ShaderMaterial.new()
	glass.shader = load("res://scripts/terrain_lens.gdshader")
	lens.material = glass
	lens.visible = false
	layer.add_child(lens)
	# And what else gets on the glass: the sun's flare, ash, snow (`_glass`).
	glass_over = ColorRect.new()
	glass_over.set_anchors_preset(Control.PRESET_FULL_RECT)
	glass_over.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var laid := ShaderMaterial.new()
	laid.shader = load("res://scripts/terrain_glass.gdshader")
	glass_over.material = laid
	glass_over.visible = false
	layer.add_child(glass_over)
	if RenderingServer.get_current_rendering_method() == "mobile":
		# The finish goes over the 3D view, drawn at its size, and not over every dot of the screen.
		finish.visible = false
		finish_3d = MeshInstance3D.new()
		var over_all := QuadMesh.new()
		over_all.size = Vector2.ONE
		finish_3d.mesh = over_all
		var over := ShaderMaterial.new()
		over.shader = load("res://scripts/terrain_finish_3d.gdshader")
		over.render_priority = 127 # after the rays and everything else
		finish_3d.material_override = over
		finish_3d.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		finish_3d.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		finish_3d.extra_cull_margin = 16000.0
		add_child(finish_3d)

func _fill() -> void:
	# The sky's light on everything. Without traced bounce light it stands in for what the sunlit ground would
	# throw back, and it is the listener's own measure of how shut in they are that keeps it out of a cave, so
	# whatever is in there with them (a boulder, another player) is as dark as the walls.
	inside = lerpf(inside, shut, 1.0 - exp(-get_process_delta_time() * 3.0))
	var traced := env.sdfgi_enabled
	# Whoever goes under ground lights their lamp, and puts it out coming back into the day (L is still theirs:
	# a lamp put out by hand stays out until they have been out and in again). A cave was black, and nothing
	# said there was a lamp.
	if lite and not underwater and inside > 0.001:
		env.fog_light_color = haze_out * lerpf(1.0, HAZE_UNDER, inside)
	var deep := inside > (0.35 if lamp_in else 0.7)
	if deep != lamp_in:
		lamp_in = deep
		if warm == null or not is_instance_valid(warm):
			if not lamp_by_hand:
				lamp.visible = deep and not underwater
			lamp_by_hand = false
	env.ambient_light_energy = 1.0 if traced else FILL * lerpf(1.0, FILL_INSIDE, inside) * lerpf(moon_eye, 1.0, inside) / sky_held
	# Part of it is the colour of the sun come back off the ground, or shade is all the blue of the sky.
	env.ambient_light_sky_contribution = 1.0 if traced else 1.0 - BOUNCE_SHARE
	# A low sun rakes the ground and little comes back off it: shade then is the sky's, cool against the gold,
	# or bark and the forest floor are terracotta on every side.
	var back := sun.light_color * Color(1.0, 0.86, 0.66)
	if not by_moon:
		back = (Color(0.70, 0.74, 0.90) * SHADE_COOL).lerp(back, smoothstep(0.08, 0.45, sun_high))
	env.ambient_light_color = back * (sun.light_energy / 3.4)
	# Twilight: the sun's lamp goes out as it touches the horizon and the moon's is not yet lit, and for that
	# while the wood under a still bright sky was near black. The whole sky's afterglow lights the land then,
	# cool and from no side.
	var dusk := smoothstep(-0.24, -0.03, sun_high) * (1.0 - smoothstep(0.0, 0.07, sun_high)) * (1.0 - inside)
	if not traced and dusk > 0.0:
		env.ambient_light_color += Color(0.50, 0.56, 0.78) * (TWILIGHT * dusk)
	env.volumetric_fog_ambient_inject = 0.12 if traced else MIST_FILL
	material.set_shader_parameter("roof_dark", 0.7 if traced else ROOF_DARK)

# ---- the weather ----

func _make_weather() -> void:
	# Rain: streaks that fall round the camera and stop at whatever is over the ground there, so there is none
	# in a cave or under an overhang. The card keeps a picture of the ground's height from above for that.
	rain_roof = GPUParticlesCollisionHeightField3D.new()
	rain_roof.size = Vector3(56.0, 64.0, 56.0)
	rain_roof.resolution = GPUParticlesCollisionHeightField3D.RESOLUTION_512
	rain_roof.update_mode = GPUParticlesCollisionHeightField3D.UPDATE_MODE_WHEN_MOVED
	rain_roof.heightfield_mask = 2 # the ground alone: not grass, plants, people, nor the sheet the sun's rays are drawn on
	add_child(rain_roof)
	splashes = GPUParticles3D.new()
	splashes.amount = 2600
	splashes.lifetime = 0.22
	splashes.one_shot = false
	splashes.emitting = false
	splashes.visibility_aabb = AABB(Vector3.ONE * -40.0, Vector3.ONE * 80.0)
	splashes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	splashes.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	var hop := ParticleProcessMaterial.new()
	hop.direction = Vector3.UP
	hop.spread = 55.0
	hop.initial_velocity_min = 0.6
	hop.initial_velocity_max = 1.6
	hop.gravity = Vector3(0.0, -9.0, 0.0)
	hop.scale_min = 0.5
	hop.scale_max = 1.2
	splashes.process_material = hop
	var bead := QuadMesh.new()
	bead.size = Vector2(0.035, 0.035)
	splashes.draw_pass_1 = bead
	var wet_look := StandardMaterial3D.new()
	wet_look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	wet_look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	wet_look.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	wet_look.albedo_color = Color(0.8, 0.85, 0.9, 0.35)
	splashes.material_override = wet_look
	add_child(splashes)

	rain = GPUParticles3D.new()
	rain.amount = RAIN_DROPS
	rain.lifetime = 1.3
	rain.preprocess = 1.3
	rain.randomness = 1.0
	rain.amount_ratio = 0.0
	rain.emitting = false
	rain.visibility_aabb = AABB(Vector3(-30.0, -40.0, -30.0), Vector3(60.0, 60.0, 60.0))
	rain.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY
	rain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rain.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	var fall := ParticleProcessMaterial.new()
	fall.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	fall.emission_box_extents = Vector3(20.0, 1.0, 20.0)
	fall.direction = Vector3.DOWN
	fall.spread = 1.5
	fall.initial_velocity_min = 16.0
	fall.initial_velocity_max = 21.0
	fall.gravity = Vector3(0.0, -3.0, 0.0)
	fall.collision_mode = ParticleProcessMaterial.COLLISION_HIDE_ON_CONTACT
	fall.sub_emitter_mode = ParticleProcessMaterial.SUB_EMITTER_AT_COLLISION
	fall.sub_emitter_amount_at_collision = 1
	rain.process_material = fall
	var streak := QuadMesh.new()
	streak.size = Vector2(0.009, 0.5)
	rain.draw_pass_1 = streak
	var streaked := ShaderMaterial.new()
	streaked.shader = load("res://scripts/terrain_drops.gdshader")
	rain.material_override = streaked
	add_child(rain)
	rain.sub_emitter = rain.get_path_to(splashes)

	# What a gale carries: leaves and grass, low and fast, the way the wind goes.
	blown = GPUParticles3D.new()
	blown.amount = 260
	blown.lifetime = 1.8
	blown.randomness = 1.0
	blown.amount_ratio = 0.0
	blown.emitting = false
	blown.visible = false
	blown.visibility_aabb = AABB(Vector3(-10.0, -12.0, -10.0), Vector3(60.0, 24.0, 60.0))
	blown.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var carried := ParticleProcessMaterial.new()
	carried.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	carried.emission_box_extents = Vector3(3.0, 3.5, 16.0)
	carried.direction = Vector3(0.8, 0.04, 0.6).normalized()
	carried.spread = 9.0
	carried.initial_velocity_min = 13.0
	carried.initial_velocity_max = 21.0
	carried.gravity = Vector3(0.0, -1.2, 0.0)
	carried.angular_velocity_min = -540.0
	carried.angular_velocity_max = 540.0
	carried.turbulence_enabled = true
	carried.turbulence_noise_strength = 1.4
	carried.turbulence_noise_scale = 2.5
	carried.scale_min = 0.6
	carried.scale_max = 1.6
	blown.process_material = carried
	var scrap := QuadMesh.new()
	scrap.size = Vector2(0.07, 0.035)
	blown.draw_pass_1 = scrap
	var scrap_look := StandardMaterial3D.new()
	scrap_look.cull_mode = BaseMaterial3D.CULL_DISABLED
	scrap_look.albedo_color = Color(0.36, 0.33, 0.16)
	scrap_look.roughness = 0.9
	blown.material_override = scrap_look
	add_child(blown)

	# Snow: what rain is on high ground. Slow, snow_soft, going where the wind takes it.
	snow = GPUParticles3D.new()
	snow.amount = 3200
	snow.lifetime = 7.0
	snow.preprocess = 7.0
	snow.randomness = 1.0
	snow.amount_ratio = 0.0
	snow.emitting = false
	snow.visible = false
	snow.visibility_aabb = AABB(Vector3(-30.0, -30.0, -30.0), Vector3(60.0, 50.0, 60.0))
	snow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	snow.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	var snow_settle := ParticleProcessMaterial.new()
	snow_settle.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	snow_settle.emission_box_extents = Vector3(18.0, 6.0, 18.0)
	snow_settle.direction = Vector3.DOWN
	snow_settle.spread = 18.0
	snow_settle.initial_velocity_min = 1.4
	snow_settle.initial_velocity_max = 2.6
	snow_settle.gravity = Vector3.ZERO
	snow_settle.turbulence_enabled = true
	snow_settle.turbulence_noise_strength = 0.6
	snow_settle.turbulence_noise_scale = 3.0
	snow_settle.scale_min = 0.6
	snow_settle.scale_max = 1.5
	snow.process_material = snow_settle
	var snow_flake := QuadMesh.new()
	snow_flake.size = Vector2(0.035, 0.035)
	snow.draw_pass_1 = snow_flake
	var snow_white := StandardMaterial3D.new()
	snow_white.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	snow_white.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	snow_white.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	snow_white.albedo_color = Color(0.93, 0.95, 1.0, 0.85)
	var snow_round := GradientTexture2D.new()
	snow_round.fill = GradientTexture2D.FILL_RADIAL
	snow_round.fill_from = Vector2(0.5, 0.5)
	snow_round.fill_to = Vector2(0.5, 0.0)
	snow_round.width = 32
	snow_round.height = 32
	var snow_soft := Gradient.new()
	snow_soft.set_color(0, Color(1, 1, 1, 1))
	snow_soft.set_color(1, Color(1, 1, 1, 0))
	snow_round.gradient = snow_soft
	snow_white.albedo_texture = snow_round
	snow.material_override = snow_white
	add_child(snow)

	flakes = GPUParticles3D.new()
	flakes.amount = 2400
	flakes.lifetime = 9.0
	flakes.preprocess = 9.0
	flakes.randomness = 1.0
	flakes.amount_ratio = 0.0
	flakes.emitting = false
	flakes.visibility_aabb = AABB(Vector3.ONE * -26.0, Vector3.ONE * 52.0)
	flakes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flakes.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	var adrift := ParticleProcessMaterial.new()
	adrift.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	adrift.emission_box_extents = Vector3(16.0, 6.0, 16.0)
	adrift.spread = 35.0
	adrift.initial_velocity_min = 0.15
	adrift.initial_velocity_max = 0.7
	adrift.scale_min = 0.025
	adrift.scale_max = 0.085
	adrift.turbulence_enabled = true
	adrift.turbulence_noise_strength = 0.5
	adrift.turbulence_noise_scale = 2.5
	adrift.turbulence_influence_min = 0.04
	adrift.turbulence_influence_max = 0.14
	var come_go := Curve.new()
	come_go.add_point(Vector2(0.0, 0.0))
	come_go.add_point(Vector2(0.12, 1.0))
	come_go.add_point(Vector2(0.8, 1.0))
	come_go.add_point(Vector2(1.0, 0.0))
	var coming := CurveTexture.new()
	coming.curve = come_go
	adrift.alpha_curve = coming
	flakes.process_material = adrift
	flakes.draw_pass_1 = QuadMesh.new()
	var alight := ShaderMaterial.new()
	alight.shader = load("res://scripts/terrain_flakes.gdshader")
	flakes.material_override = alight
	add_child(flakes)

	# The stroke itself: a ragged line of light, drawn for the blink it lasts.
	bolt = MeshInstance3D.new()
	bolt.mesh = ImmediateMesh.new()
	var white := StandardMaterial3D.new()
	white.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	white.albedo_color = Color(0.85, 0.9, 1.0)
	white.emission_enabled = true
	white.emission = Color(0.8, 0.88, 1.0)
	white.emission_energy_multiplier = 6.0
	white.cull_mode = BaseMaterial3D.CULL_DISABLED
	white.disable_fog = true
	bolt.material_override = white
	bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bolt.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	bolt.visible = false
	add_child(bolt)
	# The game opens under a clear sky, and the weather goes on from there.
	if not online:
		clock = maxf(terrain.weather_when(SEED, 0.0, 0), 0.0)
	_take_sky(terrain.weather(SEED, clock), 1.0)

func weather_next() -> String:
	# On to the next weather of another kind than this: clear, overcast, rain, storm, the two strange ones, and
	# round again.
	var now := 5 if sky_now["ether"] > 0.5 else (4 if sky_now["fallout"] > 0.5 else (3 if storming else (2 if sky_now["rain"] > 0.3 else (1 if sky_now["cloud"] > 0.6 else 0))))
	if weather_pick < 0:
		weather_pick = now
	weather_pick = (weather_pick + 1) % WEATHER_KINDS.size()
	return weather_to(weather_pick)

func weather_to(kind: int) -> String:
	# The clock put on to when that kind of weather next comes, so it goes on from there as it would have.
	var when: float = terrain.weather_when(SEED, clock, kind)
	if when >= 0.0:
		# The hour and the moon stay as they were: it is the weather that is wanted.
		day_shift -= (when - clock) / DAY_SECS
		moon_shift -= (when - clock) / DAY_SECS / 8.0
		clock = when
		struck_second = int(floor(clock)) - 1
		strikes_due.clear()
	return WEATHER_KINDS[kind]

func _take_sky(to: Dictionary, share: float) -> void:
	for part in sky_now:
		sky_now[part] = lerpf(sky_now[part], to[part], share)
	storming = to["storm"]

func _weather(delta: float) -> void:
	# The clock: the server's in its world, so everybody there has the one sky.
	if online and net.get("stage", "") == "playing":
		var theirs: float = net["tick"] / 60.0
		clock = theirs if absf(clock + delta - theirs) > 1.0 else clock + delta
	else:
		clock += delta
	# The hour and the moon, by the same clock. Whoever has moved the hour since (the , and . keys, a tool) has
	# put it on or back by that much.
	if day_last >= 0.0 and absf(day - day_last) > 0.000001:
		day_shift += day - day_last
	if day_runs:
		var h: Vector2 = terrain.hour(DAY_BEGAN, clock)
		day = fposmod(h.x + (0.0 if online else day_shift), 1.0)
		moon = fposmod(h.y + (0.0 if online else moon_shift), 1.0)
		_set_day()
	day_last = day
	# The air eases to what it is, so a clock put on does not snap the sky over.
	_take_sky(terrain.weather(SEED, clock), 1.0 - exp(-delta * 0.5))
	var cloud: float = sky_now["cloud"]
	var raining: float = sky_now["rain"]
	# The ground soaks in the rain and dries after it, quicker under a clear sky.
	wetness = clampf(wetness + delta * (raining / SOAK_SECS - (1.0 - smoothstep(0.0, 0.1, raining)) * (1.5 - cloud) / DRY_SECS), 0.0, 1.0)
	RenderingServer.global_shader_parameter_set("weather_wind", sky_now["wind"])
	RenderingServer.global_shader_parameter_set("weather_rain", raining)
	RenderingServer.global_shader_parameter_set("weather_wet", wetness)
	rock_material.roughness = lerpf(0.9, 0.45, wetness)
	# The sky's picture is made again only when it has changed enough to see: its light on the ground is worked
	# out from it each time.
	var fallout: float = sky_now["fallout"]
	var ether: float = sky_now["ether"]
	var want := [snappedf(lerpf(0.5, 1.0, smoothstep(0.0, 0.6, cloud)), 0.02), snappedf(smoothstep(0.4, 1.0, cloud), 0.02), snappedf(raining, 0.04), snappedf(fallout, 0.03), snappedf(ether, 0.03)]
	if want != sky_set:
		sky_set = want
		for sees_sky: ShaderMaterial in [sky_air, water_material]:
			sees_sky.set_shader_parameter("cloud", want[0])
			sees_sky.set_shader_parameter("overcast", want[1])
			sees_sky.set_shader_parameter("gloom", want[2])
			sees_sky.set_shader_parameter("fallout", want[3])
			sees_sky.set_shader_parameter("ether", want[4])
		sky_day = -1.0
		_set_day()
	# Strange weather: fallout's dust settles while it comes down and is a good while going; the ethereal's
	# light is in things only while it lasts. Ash falls, motes rise, and neither under a roof.
	RenderingServer.global_shader_parameter_set("weather_time", fmod(Time.get_ticks_msec() / 1000.0, 3600.0))
	settled = clampf(settled + delta * (fallout / 20.0 - (1.0 - fallout) / 90.0), 0.0, 1.0)
	# By night the eye is wide open, and they need be no brighter than embers.
	var seen := lerpf(0.3, 0.45, smoothstep(0.03, 0.6, day_light))
	var glow := Color(0.10, 0.52, 0.62) * ether * 0.30 * seen if ether > settled * 0.6 else Color(0.34, 0.85, 0.07) * settled * 0.22 * seen
	RenderingServer.global_shader_parameter_set("weather_glow", Vector4(glow.r, glow.g, glow.b, 1.0 if ether > settled * 0.6 else 0.0))
	var strange := maxf(fallout, ether)
	flakes.emitting = strange > 0.02
	flakes.visible = strange > 0.005
	flakes.amount_ratio = clampf(strange * (1.0 - shut), 0.0, 1.0)
	flakes.global_position = camera.global_position + Vector3.UP * 2.0
	var adrift := flakes.process_material as ParticleProcessMaterial
	var rising := ether > fallout
	adrift.direction = Vector3(0.2, 1.0, 0.1) if rising else Vector3(0.5, -1.0, 0.35)
	adrift.gravity = Vector3(0.0, 0.10, 0.0) if rising else Vector3(0.0, -0.22, 0.0)
	flakes.material_override.set_shader_parameter("tint", Vector3(0.35, 0.85, 1.0) if rising else Vector3(0.72, 1.0, 0.30))
	flakes.material_override.set_shader_parameter("strength", lerpf(1.6, 0.5, smoothstep(0.1, 0.9, day_light)))
	# Rain where the camera is, slanted by the wind, a little ahead of where it looks.
	var eye := camera.global_position
	var ahead := Vector3(-sin(yaw), 0.0, -cos(yaw)) * 6.0
	rain.emitting = raining > 0.01 and not underwater
	rain.amount_ratio = clampf(raining * raining * 0.45 + raining * 0.55, 0.0, 1.0)
	if lite:
		# Drawn by the Mobile renderer the drops are not stopped by the ground over a cave: none fall while
		# the player is under a roof.
		rain.amount_ratio *= 1.0 - smoothstep(0.3, 0.8, inside)
	# On high ground it falls as snow: above the snow line, with a band below it where the two are mixed.
	# and in a cold snap lower, down to the sea: sleet as it turns, then snow.
	var snap := smoothstep(0.3, 0.75, float(sky_now["cold"]))
	cold = maxf(smoothstep(SNOW_LINE - 25.0, SNOW_LINE + 15.0, eye.y) if country else 0.0, snap)
	# Snow that has been falling lies, lower the longer it has; and goes again after: by the weather of the last
	# few minutes, which is the same for everyone.
	snow_look -= delta
	if snow_look <= 0.0:
		snow_look = 2.0
		var fell := 0.0
		for back in 6:
			var then: Dictionary = terrain.weather(SEED, clock - back * 40.0)
			fell += float(then["rain"]) * smoothstep(0.45, 0.75, float(then["cold"])) / 6.0
		snow_lies = fell
	snow_line_now = lerpf(snow_line_now, SNOW_LINE - smoothstep(0.05, 0.6, snow_lies) * 260.0, 1.0 - exp(-delta * 0.25))
	RenderingServer.global_shader_parameter_set("snow_line", snow_line_now)
	# Sleet comes down faster than snow does.
	var settling := snow.process_material as ParticleProcessMaterial
	settling.initial_velocity_min = lerpf(7.0, 1.4, smoothstep(0.5, 0.95, cold))
	settling.initial_velocity_max = lerpf(10.0, 2.6, smoothstep(0.5, 0.95, cold))
	# A gale carries leaves and bits of grass across on it.
	var gale := smoothstep(0.8, 0.97, float(sky_now["wind"])) * (1.0 - smoothstep(0.3, 0.8, inside)) * (0.0 if underwater else 1.0)
	blown.emitting = gale > 0.02
	blown.visible = gale > 0.01
	blown.amount_ratio = gale
	blown.global_position = eye + ahead * 0.5 - Vector3(0.8, 0.0, 0.6).normalized() * 14.0 + Vector3.UP * 1.5
	snowing = raining * cold
	rain.amount_ratio *= 1.0 - cold
	snow.emitting = snowing > 0.01 and not underwater
	snow.visible = snowing > 0.005
	snow.amount_ratio = clampf(snowing * (1.0 - smoothstep(0.3, 0.8, inside)), 0.0, 1.0)
	snow.global_position = eye + ahead * 0.6 + Vector3.UP * 9.0
	var drift: float = float(sky_now["wind"])
	(snow.process_material as ParticleProcessMaterial).direction = Vector3(0.9 * drift, -1.0, 0.7 * drift).normalized()
	rain.global_position = eye + ahead + Vector3.UP * 13.0
	var slant: float = sky_now["wind"] * 0.38
	(rain.process_material as ParticleProcessMaterial).direction = Vector3(0.8 * slant, -1.0, 0.6 * slant).normalized()
	rain.material_override.set_shader_parameter("lit", clampf(day_light * (1.0 - cloud * 0.35), 0.10, 1.0) * (1.0 + (flash_much * 3.0 if flashing else 0.0)))
	# The picture of the ground's height is taken again only when the camera has gone some way.
	# And not at all in the dry: it is the whole ground drawn again from above.
	rain_roof.visible = raining > 0.005 and not has_meta("noroof")
	if rain_roof.visible:
		rain_roof.global_position = (eye / 6.0).round() * 6.0
	rain.visible = raining > 0.005
	_lightning(delta)

func _lightning(delta: float) -> void:
	# Strokes are the weather's own (`terrain::weather::strike`): everybody sees each one, in the same place.
	var second := int(floor(clock))
	if second != struck_second:
		struck_second = second
		var d: Dictionary = terrain.strike(SEED, second)
		if not d.is_empty():
			strikes_due.append(d)
	for i in range(strikes_due.size() - 1, -1, -1):
		var d: Dictionary = strikes_due[i]
		if clock >= d["when"]:
			strikes_due.remove_at(i)
			_strike(d)
	for i in range(claps_due.size() - 1, -1, -1):
		var c: Dictionary = claps_due[i]
		if clock >= c["when"]:
			claps_due.remove_at(i)
			_thunder(c["far"])
	# The flash: two or three flickers in a third of a second. While it lasts the sun lamp is the lightning's,
	# shadows and all, from where it struck.
	var since := clock - flash_from
	var bright := 0.0
	if since < 0.5:
		bright = (1.0 if since < 0.07 else (0.15 if since < 0.13 else (0.85 if since < 0.20 else (0.1 if since < 0.25 else 0.5 * (1.0 - smoothstep(0.25, 0.5, since)))))) * flash_much
	# By night the eye is wide open, and a little light is a great deal.
	var to_eye := lerpf(0.10, 0.26, smoothstep(0.03, 0.8, day_light))
	RenderingServer.global_shader_parameter_set("weather_flash", bright * to_eye)
	bolt.visible = since < 0.20 and not (since > 0.07 and since < 0.13)
	if bright > 0.01:
		flashing = true
		sun.visible = true
		sun.look_at_from_position(Vector3.ZERO, -Vector3(flash_way.x, 0.75, flash_way.z).normalized(), Vector3.UP)
		sun.light_color = Color(0.72, 0.80, 1.0)
		sun.light_energy = bright * 4.0 * to_eye
		sun.light_volumetric_fog_energy = 0.25 # or the rain's own haze is a white wall
	elif flashing:
		flashing = false
		sun.light_volumetric_fog_energy = 1.0
		_set_day()

func _strike(d: Dictionary) -> void:
	strikes_seen += 1
	var turn: float = d["bearing"] * TAU
	var far: float = d["far"]
	flash_way = Vector3(cos(turn), 0.0, sin(turn))
	flash_from = clock
	flash_much = clampf(1.15 - far / 2600.0, 0.3, 1.0)
	RenderingServer.global_shader_parameter_set("weather_bolt", Vector3(flash_way.x, 0.45, flash_way.z).normalized())
	claps_due.append({"when": clock + far / 343.0, "far": far})
	# Drawn no further off than can be seen, and as much smaller: from the cloud to the ground in a ragged line,
	# with a fork or two that do not reach it.
	var dice := RandomNumberGenerator.new()
	dice.seed = int(d["when"] * 1000.0)
	var shown := minf(far, 1400.0)
	var foot := Vector3(pos.x, 0.0, pos.z) + flash_way * shown
	var wide: float = 1e9 if country else ACROSS * terrain.chunk_size()
	foot.y = _ground_at(clampf(foot.x, 0.0, wide), clampf(foot.z, 0.0, wide)) - 4.0
	var tall := shown * 0.55 + 120.0
	var im := bolt.mesh as ImmediateMesh
	im.clear_surfaces()
	var side := flash_way.cross(Vector3.UP).normalized()
	_bolt_line(im, dice, foot + Vector3.UP * tall + side * dice.randf_range(-0.2, 0.2) * tall, foot, side, shown * 0.0022, 26)
	for k in dice.randi_range(1, 3):
		var from := foot + Vector3.UP * tall * dice.randf_range(0.35, 0.8)
		_bolt_line(im, dice, from, from + side * dice.randf_range(-0.3, 0.3) * tall + Vector3.DOWN * tall * dice.randf_range(0.15, 0.3), side, shown * 0.001, 10)

func _bolt_line(im: ImmediateMesh, dice: RandomNumberGenerator, from: Vector3, to: Vector3, side: Vector3, wide: float, joints: int) -> void:
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	var long := from.distance_to(to)
	var drift := 0.0
	for i in joints + 1:
		var t := float(i) / joints
		drift = (drift + dice.randf_range(-1.0, 1.0) * long * 0.035) * (1.0 if i < joints else 0.0) # the last is where it lands
		var at := from.lerp(to, t) + side * drift * (1.0 - t * 0.3)
		var half := wide * lerpf(1.0, 0.55, t)
		im.surface_add_vertex(at - side * half)
		im.surface_add_vertex(at + side * half)
	im.surface_end()

func _thunder(far: float) -> void:
	# Near to, a crack and its roll; far off, only the roll, later and lower. Less of either down a cave.
	var near := far < 1100.0
	var takes := thunder_near if near else thunder_far
	if takes.is_empty() or not sound_on:
		return
	var v: AudioStreamPlayer = thunders[0]
	for t in thunders:
		if not t.playing:
			v = t
	v.stream = takes[randi() % takes.size()]
	v.volume_db = (-1.0 - far / 280.0 if near else -5.0 - (far - 1100.0) / 320.0) - shut * 9.0
	v.pitch_scale = randf_range(0.92, 1.05)
	v.play()

const CLOUD_SHADE := 0.62        # how much darker the land is under a cloud's shadow
const EYE_OPENS := 2.2
const EYE_MOON := 2.5
const LAMP_COLOUR := 0.95         # and by lamplight under ground: at the day's 1.2 a lamplit chamber was all orange
const NIGHT_COLOUR := 0.7         # how much of its colour the picture keeps by night (1.2 by day)
const MOONLIGHT := 0.8           # a full moon's light: 0.42 left a moonlit meadow black at one's feet
var moon_eye := 1.0
const SKY_HELD := 0.42
var sky_held := 1.0

func _light_air() -> void:
	# With neither sun nor moon (a storm's cloud at night, the dark of the moon) the land was black on the
	# screen: the sky's own light is made more of, as an eye grown used to the dark makes more of it, and the
	# land can be made out. It is the light that is raised and not the exposure: the Mobile renderer keeps
	# ten bits a colour, and a dark picture shown brighter comes out in bands.
	var lit: float = sun.light_energy if sun.visible else 0.0
	var eye := 1.0 + EYE_OPENS * (1.0 - smoothstep(0.01, 0.12, lit))
	# Under a moon the land takes more of the sky's light, and the sky itself is left as dark as it was: a
	# moonlit meadow was a black foreground under a lit sky. (`_fill` uses it.)
	moon_eye = 1.0 + EYE_MOON * (1.0 - smoothstep(0.12, 1.2, lit))
	# With the exposure raised for a low sun (below), the sky toward it went to plain white from the horizon
	# half way up: the sky is shown that much less bright, and the land given its light back (`_fill`).
	# (Held by where the sun stands and not by how strong its light is: as the sun set its light went and the
	# sky was let go with the exposure still raised, a sheet of plain white behind black trees.)
	sky_held = lerpf(1.0, SKY_HELD, pow(air_lit, 0.4) * smoothstep(-0.14, -0.04, sun_high)) if lite else 1.0
	env.background_energy_multiplier = lerpf(env.background_energy_multiplier, eye * sky_held, 0.05)
	# Water mirrors the sky as it is shown, or a lake under a low sun is a white band, brighter than its sky.
	water_material.set_shader_parameter("sky_shown", env.background_energy_multiplier)
	# How rough the water is: the wind raises it and rain beats it up, and through a day it is glass before
	# dawn and at its roughest in the afternoon's breeze. (0.3 is a fair midday; a storm is past 1.)
	var breeze := 0.5 + 0.5 * cos((day - 0.625) * TAU)
	water_rough = lerpf(water_rough, clampf(float(sky_now["wind"]) * 0.75 + float(sky_now["rain"]) * 0.45 + (breeze - 0.6) * 0.32 - float(sky_now["mist"]) * 0.15, 0.03, 1.4), 0.02)
	water_material.set_shader_parameter("rough", water_rough)
	if lite:
		# The Mobile renderer shows a clear noon about 0.6 times as bright as Forward+ does; and where
		# Forward+ has the mist's volume (low sun, night, weather) that volume is itself full of light, which
		# plain haze is not. Both are made up in the exposure: measured against Forward+ at five hours.
		env.tonemap_exposure = lerpf(env.tonemap_exposure, lerpf(1.65, 3.1, pow(air_lit, 0.4)), 0.05)
	# By night the eye sees little colour: a moonlit wood in full green was a day with the lights turned down.
	env.adjustment_saturation = lerpf(env.adjustment_saturation, lerpf(lerpf(NIGHT_COLOUR, LAMP_COLOUR, inside), lerpf(1.2, LAMP_COLOUR, inside), smoothstep(-0.08, 0.06, sun_high)), 0.05) # (a lamp underground keeps its colours)
	_fill()
	# Rays and motes go with the camera, and are nothing in a cave, under water or without a sun.
	rays.position = camera.position
	motes.position = camera.position + Vector3.UP * 1.5
	leaf_fall.position = pos
	leaf_fall.visible = not underwater and trees != null
	leaf_fall.process_material.set_shader_parameter("thick", clampf(0.22 + float(sky_now["wind"]) * 0.9, 0.0, 1.0))
	# The mist's volume costs 3 to 4 ms a frame at full size whatever is in it, so it is there only when there
	# is mist to see: toward either end of the day and at night, in weather, under ground and under water. In
	# the clear air of the middle of a fair day the haze over distance is all there is, and that is plain fog.
	var misty := mist_on and (underwater or inside > 0.02 or air_clear < 0.995)
	if env.volumetric_fog_enabled != misty:
		env.volumetric_fog_enabled = misty
	var much := glare * (1.0 - shut) * (0.0 if underwater or not mist_on or flashing else 1.0)
	much *= 1.0 - smoothstep(0.35, 0.9, float(sky_now["cloud"]))
	rays.visible = much > 0.02 and camera.basis.z.dot(sun_way) < -0.3
	motes.visible = much > 0.02 and float(sky_now["rain"]) < 0.05
	rays.material_override.set_shader_parameter("strength", much * 0.85)
	motes.material_override.set_shader_parameter("strength", much * 1.6)

func _make_flow() -> void:
	# Which way air and water go over the ground: the wind, turned aside by what rises before it and drawn down
	# slopes, and on the pond a slow turn along its shore. And how high the ground is, for the mist to lie by.
	var size: float = ACROSS * terrain.chunk_size()
	var n := FLOW_ACROSS
	if country:
		# No picture of a whole country's air: the wind as it blows, over ground taken as level with the sea.
		size = 1.0e6
		n = 2
	var high := PackedFloat32Array()
	high.resize(n * n)
	for j in n:
		for i in n:
			high[j * n + i] = terrain.sea_level() if country else _ground_at((i + 0.5) * size / n, (j + 0.5) * size / n)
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
			if h < water_y + 0.4 and off.length() < 60.0 and not country:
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
	if country:
		var from: float = terrain.land_height(x, z) + 30.0
		var t: float = terrain.raycast(Vector3(x, from, z), Vector3.DOWN, 90.0)
		return from - maxf(t, 0.0)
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

func _drowned(p: Vector3, out: Dictionary) -> bool:
	# Whether a point of the ground's surface is under water, or just at its edge. Asked from other threads,
	# where the country itself cannot be: there the shore map as it was when the job began (`_with_shore`) says.
	if not country:
		return water_over(p) > 0.0
	var dots: PackedFloat32Array = out.get("shore", PackedFloat32Array())
	if dots.is_empty():
		return p.y < water_y
	var corner: Vector2 = out["shore_corner"]
	var i := int((p.x - corner.x) / SHORE_STEP)
	var j := int((p.z - corner.y) / SHORE_STEP)
	if i < 0 or j < 0 or i >= SHORE or j >= SHORE:
		return p.y < water_y
	return p.y < dots[j * SHORE + i] + 0.1

const SHORE := 144                # dots across the shore map
const SHORE_STEP := 3.0           # and units of ground to a dot
var shore_map: ImageTexture
var shore_dots := PackedFloat32Array()
var shore_corner := Vector2.ZERO
var shore_mid := Vector2(INF, INF)
var shore_wait := 0.0

func _with_shore(out: Dictionary) -> Dictionary:
	# A job on another thread takes the shore map with it as it is now.
	if country and shore_dots.is_empty():
		_make_shore()
	out["shore"] = shore_dots
	out["shore_corner"] = shore_corner
	return out

func _make_shore() -> void:
	# How high the water stands round the player, for the ground (wet at the water's edge) and for what grows
	# (nothing under a lake). Made again when the player has walked far enough that its edge is getting near.
	shore_mid = Vector2(pos.x, pos.z)
	shore_corner = (shore_mid - Vector2.ONE * SHORE * SHORE_STEP * 0.5).floor()
	shore_dots = terrain.shore_map(shore_corner.x, shore_corner.y, SHORE, SHORE_STEP)
	if shore_dots.is_empty():
		return
	var picture := Image.create_from_data(SHORE, SHORE, false, Image.FORMAT_RF, shore_dots.to_byte_array())
	if shore_map == null:
		shore_map = ImageTexture.create_from_image(picture)
		RenderingServer.global_shader_parameter_set("shore_map", shore_map)
	else:
		shore_map.update(picture)
	RenderingServer.global_shader_parameter_set("shore_at", Vector4(shore_corner.x, shore_corner.y, SHORE * SHORE_STEP, 1.0))

func _tend_shore(delta: float) -> void:
	shore_wait -= delta
	if shore_wait > 0.0 or not country:
		return
	shore_wait = 1.0
	if Vector2(pos.x, pos.z).distance_to(shore_mid) > 60.0:
		var t0 := Time.get_ticks_usec()
		_make_shore()
		if OS.is_debug_build() and "--perf" in OS.get_cmdline_user_args():
			print("shore map made in %.1f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))

func water_over(p: Vector3) -> float:
	# How deep the water is over a point: nothing outside the pond, or above its surface.
	if country:
		# The sea is wherever the land as it was made lies under it: not in a mine dug below it.
		return maxf(terrain.water_level(p.x, p.z) - p.y, 0.0)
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
	camera.far = 16000.0 if country else 900.0
	# Eyes that take a moment to get used to the dark of a cave, and to the day outside it.
	eyes = CameraAttributesPractical.new()
	# Off: it cost half a millisecond a frame at 1920x1080 to change nothing. Measured at noon, a low sun, dawn
	# and night, looking at the sky, the ground and the sun, the picture was as bright with it as without (to
	# 2 in 100 at most): held between its limits, it never moved. (The key that switches it still does.)
	eyes.auto_exposure_enabled = false
	eyes.auto_exposure_speed = 0.7
	eyes.auto_exposure_scale = 0.4
	eyes.auto_exposure_min_sensitivity = 90.0 # eyes open so far and no further (a higher number: less far), so a cave stays dim and wants the lamp
	camera.attributes = eyes
	add_child(camera)
	camera.make_current()

	# What stands in for the player's figure in third person.
	# The player's own figure: seen in third person, and through their own eyes only by its shadow.
	body = TerrainFigure.new(STAND, Color(0.42, 0.36, 0.30), me_look, false, TerrainFigure.face_of(TerrainFigure.FACE_KEPT))
	body.drawn_on = 2
	body.shadow_only(true)
	add_child(body)

	lamp = OmniLight3D.new()
	lamp.light_color = Color(1.0, 0.84, 0.64)
	lamp.light_energy = 2.6
	lamp.omni_range = 18.0
	lamp.light_volumetric_fog_energy = 0.15 # or the mist in a cave is all that is seen
	lamp.shadow_enabled = true
	# Not of whoever carries it: held at the eye, their own arms and pick threw shadows as wide as the face
	# they were digging at, and the work could not be seen. (Their body is drawn on layer 2: `body.drawn_on`.)
	lamp.shadow_caster_mask = 0xFFFFF & ~2
	lamp.visible = false
	add_child(lamp)
	# And some of its light goes round corners, off the walls: what its shadows fall on is dim, not black.
	lamp_fill = OmniLight3D.new()
	lamp_fill.light_color = lamp.light_color
	lamp_fill.light_energy = 0.7
	lamp_fill.omni_range = 9.0
	lamp_fill.shadow_enabled = false
	lamp_fill.light_specular = 0.0
	lamp_fill.light_volumetric_fog_energy = 0.0
	lamp.add_child(lamp_fill)

func _make_help() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	help = Label.new()
	help.position = Vector2(12.0, 8.0)
	help.add_theme_font_size_override("font_size", 13)
	help.visible = false # the long line of numbers and every key: F1
	layer.add_child(help)
	# The credits: a plain dark page over the middle of the view, in the HUD's own colours.
	credits = ColorRect.new()
	credits.color = Color(0.05, 0.06, 0.07, 0.86)
	credits.set_anchors_preset(Control.PRESET_FULL_RECT)
	credits.mouse_filter = Control.MOUSE_FILTER_IGNORE
	credits.visible = false
	var page := Label.new()
	page.text = CREDITS_PAGE + "\n\nF2 closes this"
	page.set_anchors_preset(Control.PRESET_FULL_RECT)
	page.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	page.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	page.add_theme_font_size_override("font_size", 17)
	page.add_theme_color_override("font_color", Color(0.93, 0.93, 0.90))
	credits.add_child(page)
	layer.add_child(credits)
	hud = TerrainHud.new()
	if textured:
		for kind in ["brick", "timber", "soil", "rock", "sand", "grass"]:
			hud.pictures[kind] = load("%s%s_colour.jpg" % [TEXTURES, kind])
	layer.add_child(hud)
	# What is said to the others is typed here: Enter opens it and sends it, Esc puts it away.
	chat_box = LineEdit.new()
	chat_box.visible = false
	chat_box.max_length = 150
	chat_box.placeholder_text = "Say something (Enter sends, Esc closes)"
	chat_box.anchor_top = 1.0
	chat_box.anchor_bottom = 1.0
	chat_box.offset_left = 18.0
	chat_box.offset_right = 438.0
	chat_box.offset_top = -172.0
	chat_box.offset_bottom = -142.0
	chat_box.add_theme_font_size_override("font_size", 14)
	chat_box.add_theme_color_override("font_color", TerrainHud.INK)
	chat_box.add_theme_color_override("font_placeholder_color", TerrainHud.DIM)
	for state in ["normal", "focus"]:
		var box := StyleBoxFlat.new()
		box.bg_color = Color(0.05, 0.06, 0.07, 0.9)
		box.border_color = TerrainHud.GOLD
		box.set_border_width_all(1)
		box.content_margin_left = 10.0
		box.content_margin_right = 10.0
		chat_box.add_theme_stylebox_override(state, box)
	chat_box.text_submitted.connect(_chat_sent)
	layer.add_child(chat_box)
	if terrain.is_country():
		# What kind of ground the country is where, for the shaders: heath on the moor.
		var kinds := Image.create_from_data(512, 512, false, Image.FORMAT_R8, terrain.land_map(512))
		land_kinds = ImageTexture.create_from_image(kinds)
		RenderingServer.global_shader_parameter_set("land_map", land_kinds)
		RenderingServer.global_shader_parameter_set("land_size", COUNTRY)
		# The map of the country: in the corner always, and over the whole screen on M. The whole country is
		# drawn once, on other threads; the ground in view is drawn finer as it is looked at (`_charts`).
		chart_small = TerrainMap.new(true)
		chart_small.seed_of = SEED
		chart_small.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		chart_small.position = Vector2(-CHART_SMALL - 18.0, 18.0)
		chart_small.size = Vector2(CHART_SMALL, CHART_SMALL)
		layer.add_child(chart_small)
		hud.here_from = 18.0 + CHART_SMALL + 10.0
		chart = TerrainMap.new()
		chart.seed_of = SEED
		chart.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		chart.visible = false
		chart.marked.connect(func(at: Vector2) -> void: chart_small.mark = at)
		layer.add_child(chart)
		terrain.chart_ask(TerrainMap.WHOLE, 0.0, 0.0, COUNTRY, 2048)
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
	fall_sound = _sound_file("res://sounds/sfx/tree_fall.ogg")
	for kind in ["chop", "hit"]:
		for k in range(1, 7):
			if chop_sounds.size() < 6 and ResourceLoader.exists("res://sounds/sfx/%s_%d.ogg" % [kind, k]):
				chop_sounds.append(_sound_file("res://sounds/sfx/%s_%d.ogg" % [kind, k]))
		if not chop_sounds.is_empty():
			break
	for i in 6:
		var v := AudioStreamPlayer.new()
		v.bus = "World"
		add_child(v)
		voices.append(v)
	wind = _loop("res://sounds/ambience/wind.ogg")
	rain_sound = _loop("res://sounds/ambience/rain.ogg")
	downpour = _loop("res://sounds/ambience/downpour.ogg")
	geiger = _loop("res://sounds/ambience/geiger.ogg")
	bowls = _loop("res://sounds/ambience/bowls.ogg")
	for i in range(1, 4):
		var clap := _sound_file("res://sounds/sfx/thunder_%d.ogg" % i)
		if clap != null:
			thunder_near.append(clap)
	for i in range(1, 3):
		var roll := _sound_file("res://sounds/sfx/thunder_far_%d.ogg" % i)
		if roll != null:
			thunder_far.append(roll)
	for i in 3: # thunder is long: claps overlap, and must not be cut off by footsteps
		var v := AudioStreamPlayer.new()
		v.bus = "World"
		add_child(v)
		thunders.append(v)
	birds = _loop("res://sounds/ambience/forest.ogg")
	crickets = _loop("res://sounds/ambience/night.ogg")
	lapping = _loop("res://sounds/ambience/shore.ogg")
	running = _loop("res://sounds/ambience/river.ogg")

func _water_heard() -> Vector3:
	# How near the nearest water is (1 at its edge, 0 past earshot), whether it is the sea (1) or a lake or
	# river (0), and whether it runs (1 for a river), from the shore map: looked for along sixteen ways out
	# from the player.
	if not country or shore_dots.is_empty():
		return Vector3.ZERO
	var best := Vector3.ZERO
	for ring in 12:
		var far := 3.0 + ring * 7.0
		for k in 16:
			var a := TAU * (k + 0.5 * (ring % 2)) / 16.0
			var i := int((pos.x + cos(a) * far - shore_corner.x) / SHORE_STEP)
			var j := int((pos.z + sin(a) * far - shore_corner.y) / SHORE_STEP)
			if i < 0 or j < 0 or i >= SHORE or j >= SHORE:
				continue
			var level := shore_dots[j * SHORE + i]
			if level < -1000.0 or absf(level - pos.y) > 30.0:
				continue
			var sea := 1.0 if level < water_y + 0.05 else 0.0
			var near := 1.0 - far / (86.0 if sea > 0.5 else 40.0)
			if near > best.x:
				best = Vector3(near, sea, 0.0)
		if best.x > 0.0:
			# Whether it runs: asked all round at this distance and a little further, since the dot found may
			# be the bank beside the water.
			if best.y < 0.5:
				for k in 16:
					for more: float in [0.0, 5.0, 10.0]:
						var a := TAU * k / 16.0
						if Vector2(terrain.water_way(pos.x + cos(a) * (far + more), pos.z + sin(a) * (far + more))).length() > 0.05:
							best.z = 1.0
			break
	return best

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
	last_step = MATERIALS[mini(under, 11)]
	var sound: String = STEP_SOUND[mini(under, 11)]
	if under == 0 and trees != null:
		# Under trees the turf is leaf litter and bare earth (as the ground's shader draws it): it sounds of earth.
		for crown in trees.crowns_near(Vector2i(floori(pos.x / terrain.chunk_size()), floori(pos.z / terrain.chunk_size()))):
			if Vector2(pos.x - crown.x, pos.z - crown.y).length() < crown.z * 0.75:
				sound = "road"
				last_step = "litter"
				break
	var takes: Array = steps.get(sound, [])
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
	var blowing: float = sky_now["wind"]
	var raining: float = sky_now["rain"]
	wind.volume_db = lerpf(-14.0, -46.0, shut) + lerpf(-7.0, 9.0, blowing) if sound_on else -80.0
	birds.volume_db = lerpf(-20.0, -70.0, maxf(maxf(shut, night), smoothstep(0.0, 0.3, raining))) if sound_on else -80.0
	# By night the crickets, and an owl; not in rain, and not far under ground.
	crickets.volume_db = lerpf(-70.0, -19.0, night * (1.0 - shut) * (1.0 - smoothstep(0.0, 0.4, raining))) if sound_on else -80.0
	# Water near by is heard before it is seen: the sea breaking from a long way, a lake's edge only close to.
	var heard := _water_heard()
	var river := heard.z > 0.5
	water_near = lerpf(water_near, 0.0 if river else heard.x, 0.25)
	water_loud = lerpf(water_loud, heard.y, 0.25)
	river_near = lerpf(river_near, heard.x if river else 0.0, 0.25)
	running.volume_db = linear_to_db(maxf(river_near * river_near * (1.0 - shut * 0.9), 0.0001)) - 13.0 if sound_on else -80.0
	lapping.volume_db = linear_to_db(maxf(water_near * water_near * (1.0 - shut * 0.9), 0.0001)) + lerpf(-27.0, -11.0, water_loud) + blowing * 3.0 if sound_on else -80.0
	lapping.pitch_scale = lerpf(0.82, 1.0, water_loud)
	# Rain is heard less under a roof, and from further in hardly at all; light rain gives way to the downpour.
	var roofed := lerpf(0.0, -22.0, shut)
	rain_sound.volume_db = linear_to_db(maxf(smoothstep(0.0, 0.35, raining) * (1.0 - smoothstep(0.55, 1.0, raining) * 0.7), 0.0001)) - 9.0 + roofed if sound_on else -80.0
	downpour.volume_db = linear_to_db(maxf(smoothstep(0.4, 1.0, raining), 0.0001)) - 7.0 + roofed if sound_on else -80.0
	# In fallout the counter ticks, wherever one stands; the ethereal sings, and is not heard far under ground.
	geiger.volume_db = linear_to_db(maxf(float(sky_now["fallout"]), 0.0001)) - 6.0 if sound_on else -80.0
	bowls.volume_db = linear_to_db(maxf(float(sky_now["ether"]), 0.0001)) - 9.0 + roofed * 0.6 if sound_on else -80.0

# ---- meshing ----

func _stream(delta: float) -> void:
	# The country comes in round the player as they walk and is let go of behind them.
	stream_wait -= delta
	if not country or stream_wait > 0.0:
		return
	stream_wait = 0.25
	keep_wait -= 0.25
	if keep_wait <= 0.0:
		keep_wait = 60.0
		_keep_now()
	var d: Dictionary = terrain.stream(pos, RING, false)
	var fresh: Array = d["mesh"]
	for c in fresh:
		_want(c)
	if not fresh.is_empty():
		_sort_queue()
	for one: Dictionary in d["waters"]:
		_water_sheet(one)
		water_due[one["column"]] = 1.5 # and let in to whatever was dug by it before we came
	for one: Dictionary in d["trees"]:
		trees.add(one)
	var gone := {}
	for c: Vector2i in d["gone"]:
		gone[c] = true
		trees.remove(c)
		if waters.has(c):
			waters[c].queue_free()
			waters.erase(c)
	if not gone.is_empty():
		for c: Vector3i in meshes.keys():
			if gone.has(Vector2i(c.x, c.z)):
				_forget(c)
	# The sea, its mist and the wet of its shore go where the player goes.
	pond_at = Vector3(pos.x, water_y, pos.z)
	water.position = pond_at
	low_mist.position = Vector3(pos.x, water_y + 30.0, pos.z)
	material.set_shader_parameter("pond", Vector4(pos.x, water_y, pos.z, 1.0e6))

func _far(delta: float) -> void:
	# The country past the ring: squares of its heights alone, small near and bigger with distance, a quarter of
	# the country at the coarsest. One square is made a frame; the old ones go when all the new are there, so
	# there is never a hole in the land.
	if not country:
		return
	if far_material == null:
		far_material = ShaderMaterial.new()
		far_material.shader = load("res://scripts/terrain_far.gdshader")
		var n := FastNoiseLite.new()
		n.frequency = 0.012
		n.fractal_octaves = 4
		var tex := NoiseTexture2D.new()
		tex.width = 256
		tex.height = 256
		tex.seamless = true
		tex.generate_mipmaps = true
		tex.noise = n
		far_material.set_shader_parameter("mottle", tex)
		far_material.set_shader_parameter("sea", terrain.sea_level())
		far_material.set_shader_parameter("hole", (RING - 3) * terrain.chunk_size())
		far_material.set_shader_parameter("sky_soft", 6.0)
		water_material.set_shader_parameter("gives_way", (RING - 3) * terrain.chunk_size() + 3.0)
	far_material.set_shader_parameter("centre", pos)
	# Its haze, as the engine's is this frame, and the sky it takes its colour from.
	# (Colours as the engine reads them: an Environment's and a lamp's are sRGB, and are made linear before use.)
	var hz := env.fog_light_color.srgb_to_linear()
	var sn := sun.light_color.srgb_to_linear()
	far_material.set_shader_parameter("haze_colour", Vector3(hz.r, hz.g, hz.b) * env.fog_light_energy)
	far_material.set_shader_parameter("haze_density", env.fog_density if env.fog_enabled else 0.0)
	far_material.set_shader_parameter("haze_scatter", env.fog_sun_scatter)
	far_material.set_shader_parameter("haze_sun", Vector3(sn.r, sn.g, sn.b) * (sun.light_energy if sun.visible else 0.0))
	far_material.set_shader_parameter("haze_sky", env.fog_aerial_perspective)
	far_material.set_shader_parameter("sky_shown", env.background_energy_multiplier)
	for of_sky: String in ["height", "light", "toward", "moon", "moon_phase", "photo", "cloud", "overcast", "gloom", "fallout", "ether", "evening", "photo_sun"]:
		far_material.set_shader_parameter(of_sky, sky_air.get_shader_parameter(of_sky))
	far_wait -= delta
	if far_wait <= 0.0:
		far_wait = 0.5
		far_wanted = {}
		_far_split(16384.0, 0, 0)
	for key: Vector3i in far_wanted:
		if not far_tiles.has(key):
			var size := float(key.x)
			var d: Dictionary = terrain.far_tile(key.y * size, key.z * size, size, FAR_CELLS)
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = d["vertices"]
			arrays[Mesh.ARRAY_NORMAL] = d["normals"]
			arrays[Mesh.ARRAY_COLOR] = d["colors"]
			arrays[Mesh.ARRAY_TEX_UV] = d["wets"]
			arrays[Mesh.ARRAY_TEX_UV2] = d["steeps"]
			arrays[Mesh.ARRAY_INDEX] = d["indices"]
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			var mi := MeshInstance3D.new()
			mi.mesh = mesh
			mi.material_override = far_material
			mi.position = Vector3(key.y * size, 0.0, key.z * size)
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			mi.extra_cull_margin = 4.0
			add_child(mi)
			far_tiles[key] = mi
			return
	for key: Vector3i in far_tiles.keys():
		if not far_wanted.has(key):
			far_tiles[key].queue_free()
			far_tiles.erase(key)

func _far_split(size: float, ix: int, iz: int) -> void:
	var lo := Vector2(ix * size, iz * size)
	var near := Vector2(clampf(pos.x, lo.x, lo.x + size), clampf(pos.z, lo.y, lo.y + size))
	# (The finest reach further for their size: at 8 units a cell a sea cliff half a kilometre off was facets.)
	if size > FAR_LEAST and near.distance_to(Vector2(pos.x, pos.z)) < size * (2.2 if size <= FAR_LEAST * 2.0 else 1.6):
		for k in 4:
			_far_split(size * 0.5, ix * 2 + k % 2, iz * 2 + k / 2)
	else:
		far_wanted[Vector3i(int(size), ix, iz)] = true

func _take_up() -> void:
	# A country left off is taken up again: its seed, and what was done to it.
	if "--fresh" in OS.get_cmdline_user_args() or not FileAccess.file_exists(KEEP):
		return
	var f := FileAccess.open(KEEP, FileAccess.READ)
	var head: Variant = f.get_var()
	if typeof(head) != TYPE_DICTIONARY or head.get("seed") != SEED or head.get("land", 1) != LAND:
		push_warning("the kept country is of another seed or an older shape of land, and is left alone")
		return
	var size := f.get_32()
	var packed := f.get_buffer(f.get_length() - f.get_position())
	var back: int = terrain.country_restore(packed.decompress(size, FileAccess.COMPRESSION_ZSTD)) if size > 0 else 0
	if back < 0:
		push_warning("the kept country cannot be read, and is left alone")
		return
	kept = head
	pos = head["pos"]
	trees.felled = head.get("felled", {})
	print("country taken up: %d chunks changed" % back)

func _keep_now() -> void:
	if not country or online or "--fresh" in OS.get_cmdline_user_args():
		return
	var raw: PackedByteArray = terrain.country_changes()
	var f := FileAccess.open(KEEP + ".new", FileAccess.WRITE)
	if f == null:
		return
	f.store_var({"seed": SEED, "land": LAND, "pos": pos, "yaw": yaw, "pitch": pitch, "bag": terrain.bag(), "health": health, "day": day, "clock": clock, "felled": trees.felled, "kit": terrain.kit_bytes(), "wears": true})
	f.store_32(raw.size())
	if raw.size() > 0:
		f.store_buffer(raw.compress(FileAccess.COMPRESSION_ZSTD))
	f.close()
	DirAccess.rename_absolute(KEEP + ".new", KEEP)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		if terrain != null and what == NOTIFICATION_WM_CLOSE_REQUEST:
			_keep_now()

# ---- grass walked through lies flat a while ----
const TROD_SECS := 600.0    # how long it lies: ten minutes, the last two of them springing back
const TROD_SIDE := 256      # the map's dots each way, half a unit each: 128 units across, about whoever plays
var trod: Array = []        # where feet have fallen: Vector3(x, z, when, by the world's own seconds)
var trod_bytes := PackedByteArray()
var trod_map: ImageTexture
var trod_corner := Vector2(INF, INF)
var trod_last := Vector3.INF
var trod_others := {}       # where each other player last left a mark
var trod_again := 0.0
var trod_now := 0.0

func _tread(delta: float) -> void:
	if not country:
		return
	trod_now += delta
	var fresh := false
	# A mark wherever somebody on the ground has gone half a unit on: ours, and theirs.
	if on_ground and not swimming and inside < 0.3 and trod_last.distance_to(pos) > 0.45:
		trod_last = pos
		trod.append(Vector3(pos.x, pos.z, trod_now))
		fresh = true
	for id: int in people:
		var who: Node3D = people[id]
		if not is_instance_valid(who) or who.position.distance_to(pos) > 60.0:
			continue
		var was: Vector3 = trod_others.get(id, Vector3.INF)
		if was.distance_to(who.position) > 0.45 and absf(terrain.land_height(who.position.x, who.position.z) - who.position.y) < 0.6:
			trod_others[id] = who.position
			trod.append(Vector3(who.position.x, who.position.z, trod_now))
			fresh = true
	trod_again -= delta
	var side := TROD_SIDE * 0.5
	var middle := trod_corner + Vector2(side, side) * 0.5
	var moved := not is_finite(trod_corner.x) or Vector2(pos.x, pos.z).distance_to(middle) > 24.0
	if moved:
		trod_corner = (Vector2(pos.x, pos.z) / 16.0).floor() * 16.0 - Vector2(side, side) * 0.5
	if not (moved or fresh or trod_again <= 0.0):
		return
	if moved or trod_again <= 0.0:
		# All of it again, every few seconds: what is old springs back, and what is older than ten minutes is forgotten.
		trod_again = 4.0
		while not trod.is_empty() and trod_now - (trod[0] as Vector3).z > TROD_SECS:
			trod.pop_front()
		if trod.size() > 6000:
			trod = trod.slice(trod.size() - 6000)
		trod_bytes.resize(TROD_SIDE * TROD_SIDE)
		trod_bytes.fill(0)
		for mark: Vector3 in trod:
			_tread_mark(mark)
	else:
		_tread_mark(trod[trod.size() - 1])
		if trod.size() > 1:
			_tread_mark(trod[trod.size() - 2])
	var picture := Image.create_from_data(TROD_SIDE, TROD_SIDE, false, Image.FORMAT_L8, trod_bytes)
	if trod_map == null:
		trod_map = ImageTexture.create_from_image(picture)
		RenderingServer.global_shader_parameter_set("trodden_map", trod_map)
	else:
		trod_map.update(picture)
	RenderingServer.global_shader_parameter_set("trodden_at", Vector3(trod_corner.x, trod_corner.y, side))

func _tread_mark(mark: Vector3) -> void:
	var left := TROD_SECS - (trod_now - mark.z)
	if left <= 0.0:
		return
	var much := int(255.0 * clampf(left / 120.0, 0.0, 1.0))
	var x := int((mark.x - trod_corner.x) * 2.0)
	var y := int((mark.y - trod_corner.y) * 2.0)
	if x < 1 or y < 1 or x >= TROD_SIDE - 1 or y >= TROD_SIDE - 1:
		return
	for dy: int in [-1, 0, 1]:
		for dx: int in [-1, 0, 1]:
			var i: int = (y + dy) * TROD_SIDE + x + dx
			var here: int = much if dx == 0 and dy == 0 else (much * 3 / 4 if dx == 0 or dy == 0 else much / 2)
			if here > trod_bytes[i]:
				trod_bytes[i] = here

var water_due := {}   # column (Vector2i) -> seconds until its water is looked at again: ground by it was dug
var water_turn := 0.0

## Ground was dug or laid at a place: the water of the columns about it may now have somewhere to go.
func _water_stirred(at: Vector3) -> void:
	if not country:
		return
	var side: float = terrain.chunk_size()
	for dx in [-1, 0, 1]:
		for dz in [-1, 0, 1]:
			var c := Vector2i(floori(at.x / side) + dx, floori(at.z / side) + dz)
			# Soon, and once more when loose ground has come to rest.
			water_due[c] = minf(water_due.get(c, 0.35), 0.35)

func _water_finds_its_level(delta: float) -> void:
	if water_due.is_empty():
		return
	for c: Vector2i in water_due.keys():
		water_due[c] -= delta
	water_turn -= delta
	if water_turn > 0.0:
		return
	# One column at a time, the nearest due first.
	var best := Vector2i.ZERO
	var found := false
	var side: float = terrain.chunk_size()
	for c: Vector2i in water_due:
		if water_due[c] <= 0.0 and (not found or Vector2(c).distance_squared_to(Vector2(pos.x, pos.z) / side) < Vector2(best).distance_squared_to(Vector2(pos.x, pos.z) / side)):
			best = c
			found = true
	if not found:
		return
	water_turn = 0.05
	var again: int = water_again.get(best, 0)
	if again < 1:
		water_again[best] = again + 1
		water_due[best] = 2.5 # once more, when what slumps has slumped
	else:
		water_again.erase(best)
		water_due.erase(best)
	var one: Dictionary = terrain.water_again(best.x, best.y)
	if (one.get("vertices", PackedVector3Array()) as PackedVector3Array).is_empty():
		if waters.has(best):
			waters[best].queue_free()
			waters.erase(best)
		return
	_water_sheet(one)
var water_again := {}

func _water_sheet(one: Dictionary) -> void:
	# The lakes and rivers over one column: a sheet at each one's own level, running the way the river runs.
	var c: Vector2i = one["column"]
	if waters.has(c):
		waters[c].queue_free()
	var verts: PackedVector3Array = one["vertices"]
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = one["ways"]
	var sheet := ArrayMesh.new()
	sheet.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.mesh = sheet
	mi.material_override = water_material
	mi.set_instance_shader_parameter("runs", 1.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mi)
	waters[c] = mi

func _forget(c: Vector3i) -> void:
	var mi: MeshInstance3D = meshes.get(c)
	if mi != null:
		total_triangles -= int(mi.get_meta("triangles", 0))
		mi.queue_free()
	meshes.erase(c)
	surfaces.erase(c)
	stamps.erase(c)
	coarse_due.erase(c)
	_drop_grass(c)
	_uproot(c)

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

## Ground that moved of itself (`_soon`) is worked out chunk by chunk over as many frames as it takes and
## shown all in the same one: shown as each was ready, a slide across the meeting of several chunks had some
## of them as they were and some as they are for frames on end, with the sea, the grass or the dark seen
## through where they no longer met. Nothing slides while one is being made (`_settle`), so all of it is of
## the ground at one moment.
var batch: Array[Vector3i] = []   # still to be worked out
var batch_made := {}              # chunk -> its surface, worked out and waiting for the rest

func _mesh_some(budget_ms: float) -> void:
	var t0 := Time.get_ticks_usec()
	while not batch.is_empty() and float(Time.get_ticks_usec() - t0) < budget_ms * 1000.0:
		var c: Vector3i = batch.pop_back()
		batch_made[c] = terrain.mesh(c)
	if batch.is_empty() and not batch_made.is_empty():
		for c: Vector3i in batch_made:
			_mesh_show(c, batch_made[c])
		batch_made.clear()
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
	arrays[Mesh.ARRAY_TEX_UV] = d["covers"] # x: how roofed over, for the ground's shader; y: how much diamond
	arrays[Mesh.ARRAY_CUSTOM0] = d["ores"]
	arrays[Mesh.ARRAY_TEX_UV2] = d["built"] # how much cut stone, and how much timber
	arrays[Mesh.ARRAY_INDEX] = d["indices"]
	return arrays

func _mesh_now(c: Vector3i) -> void:
	# (Whatever of it was waiting to be shown with others is out of date.)
	batch.erase(c)
	batch_made.erase(c)
	_mesh_show(c, terrain.mesh(c))

func _mesh_show(c: Vector3i, d: Dictionary) -> void:
	stamps[c] = int(stamps.get(c, 0)) + 1
	coarse_due.erase(c)
	var mi: MeshInstance3D = meshes.get(c)
	if mi != null and mi.mesh != null:
		total_triangles -= int(mi.get_meta("triangles", 0))
	if d.is_empty():
		if mi != null:
			mi.queue_free()
			meshes.erase(c)
		surfaces.erase(c)
		_drop_grass(c)
		_uproot(c)
		return
	# Kept until the coarser versions are made from it, so the grass, the plants and they do not each have the
	# chunk's surface worked out again (3 ms a time, on this thread).
	surfaces[c] = d
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _arrays(d), [], {}, ORE_FORMAT)
	if mi == null:
		mi = MeshInstance3D.new()
		mi.layers = 3 # the second is what the rain is stopped by (`rain_roof`)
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
		_prune_plants(c)
	total_triangles += int(d["triangles"])
	# Grass grows from the mesh, so ground that is dug or covered loses or gains it with the mesh.
	if grass.has(c) or _chunk_middle(c).distance_to(pos) < GRASS_NEAR:
		_grow_grass(c, d)

# Each chunk's coarser versions, for when it is far off: the engine picks one by how big it is on the
# screen, in the sun's shadow too. The simplifier leaves a mesh's open edges alone, so neighbours at
# different levels still meet; the odd version that did move an edge is left out. Made on other threads once a chunk has stopped changing.
static func _coarsen(arrays: Array, out: Dictionary) -> void:
	var im := ImporterMesh.new()
	var plain := arrays.duplicate() # the ores are nothing to the simplifier, and it does not know their format
	plain[Mesh.ARRAY_CUSTOM0] = null
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, plain)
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

func _spare(ms: float) -> bool:
	# Whether this frame's script has so far taken less than so long: heavy work waits a frame if not.
	return Time.get_ticks_usec() - frame_began < int(ms * 1000.0)

func _surface(c: Vector3i) -> Dictionary:
	# A chunk's surface: as it was last made if that is still to hand, else worked out again.
	return surfaces[c] if surfaces.has(c) else terrain.mesh(c)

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
		if j["kind"] == "plants" and not _spare(2.5): # nobody waits for a fern: next frame
			continue
		WorkerThreadPool.wait_for_task_completion(j["id"])
		jobs.remove_at(i)
		var c: Vector3i = j["chunk"]
		var fresh: bool = j["stamp"] == int(stamps.get(c, 0))
		var t0 := Time.get_ticks_usec()
		if j["kind"] == "grass":
			growing.erase(c)
			if meshes.has(c):
				_plant(c, j["out"]["buffer"])
				if not fresh: # the ground has changed since: this is nearer right than what was there, and again
					meshes[c].remove_meta("bare")
					var again: Dictionary = _surface(c)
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
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, j["out"]["arrays"], [], j["out"]["lods"], ORE_FORMAT)
			meshes[c].mesh = mesh
		spent["job " + j["kind"]] = int(spent.get("job " + j["kind"], 0)) + Time.get_ticks_usec() - t0
	if jobs.size() >= JOBS_MOST or _making():
		return
	var now := Time.get_ticks_msec()
	var t1 := Time.get_ticks_usec()
	for c in coarse_due:
		if coarse_due[c] <= now:
			coarse_due.erase(c)
			var d: Dictionary = _surface(c)
			surfaces.erase(c) # it has stopped changing: nothing more will ask for it soon
			if not d.is_empty():
				var arrays := _arrays(d)
				var out := {"arrays": arrays}
				_start("coarse", c, out, _coarsen.bind(arrays, out))
			spent["job coarse begun"] = int(spent.get("job coarse begun", 0)) + Time.get_ticks_usec() - t1
			break

func _exit_tree() -> void:
	if online and terrain != null:
		terrain.leave()
	for j in jobs:
		WorkerThreadPool.wait_for_task_completion(j["id"])
	jobs.clear()

func _edited(chunks: Array) -> void:
	# What was just changed is meshed at once, so the hole is there the frame it is dug: but no more of it at
	# once than EDIT_MS, nearest first. A wide brush over the corner of eight chunks was a 40 ms frame; what is
	# left is meshed first in the frames after.
	var from := Time.get_ticks_usec()
	var near := chunks.duplicate()
	near.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		return _chunk_middle(a).distance_squared_to(pos) < _chunk_middle(b).distance_squared_to(pos))
	var later := []
	for c in near:
		if Time.get_ticks_usec() - from > int(EDIT_MS * 1000.0):
			later.append(c)
			continue
		queued.erase(c)
		queue.erase(c)
		_mesh_now(c)
	later.reverse() # the nearest of them last, so first off the queue
	_soon(later)
	# Anything resting on ground that has changed may no longer be resting.
	for b in boulders:
		b["still"] = false

func _making() -> bool:
	# Whether the ground is still being made, or a great part of it made again: grass, plants and the count of
	# frames wait for that. A few chunks waiting after a dig or a slump are not it, and with ground on the move
	# there nearly always are a few.
	return queue.size() > 24

func _soon(chunks: Array) -> void:
	# Ground that moved of itself: meshed next, ahead of anything else waiting, within what a frame may spend
	# on meshing. A slump over the corner of eight chunks, all meshed there and then, was a 25 ms tick.
	for c: Vector3i in chunks:
		queue.erase(c)
		queued.erase(c)
		batch_made.erase(c)
		if not batch.has(c):
			batch.append(c)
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
	# No more of it in a tick than SETTLE_MS: with a dozen sites sliding at once it was 15 ms a tick and more,
	# the frames fell behind, and each slow frame owed more ticks. Sites that do not get their turn keep it for
	# the next tick, so heavy digging slumps a little later and the game does not slow.
	var from := Time.get_ticks_usec()
	for site: Dictionary in settling:
		site["wait"] -= 1
	# Not while the last slide is still being drawn: what is shown together must be of one moment.
	if not batch.is_empty() or not batch_made.is_empty():
		return
	for n in settling.size():
		if settling.is_empty() or Time.get_ticks_usec() - from > int(SETTLE_MS * 1000.0):
			break
		settle_next = settle_next % settling.size()
		var site: Dictionary = settling[settle_next]
		if site["wait"] > 0:
			settle_next += 1
			continue
		site["wait"] = SETTLE_EVERY
		site["calls"] += 1
		var changed: Array = terrain.settle(site["at"], site["r"], SETTLE_ROUNDS)
		if changed.is_empty() or site["calls"] > 400:
			settling.remove_at(settle_next)
		else:
			settle_next += 1
			slumps += 1
			_soon(changed)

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
		var tall := 0.72 if stalk else (lerpf(0.1, 0.25, _pick(i, 3)) if low else lerpf(0.22, 0.5, _pick(i, 3)))
		var lean := 0.06 if stalk else tall * lerpf(0.1, 0.75, _pick(i, 4))
		var droop := 0.03 if stalk else lean * lerpf(0.15, 0.6, _pick(i, 5))
		# Fewer blades and joints stand for the same grass, so each is a little wider.
		# Wider than a real blade, each standing for the many there is no drawing: at a true 5 mm the turf showed
		# between them and a meadow looked sown thin.
		var wide := (0.0035 if stalk else lerpf(0.0072, 0.0135, _pick(i, 6))) * (1.0 + (3 - joints) * 0.3)
		if low and not stalk:
			wide *= 1.7 # the short ones are the mat between the tall: broad, to hide the ground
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
	var out := _with_shore({})
	growing[c] = true
	_start("grass", c, out, _lay_out_grass.bind(d, out))

func _lay_out_grass(d: Dictionary, out: Dictionary) -> void:
	# On another thread: reads only `d` and the pond, which does not change once made.
	var verts: PackedVector3Array = d["vertices"]
	var normals: PackedVector3Array = d["normals"]
	var colors: PackedColorArray = d["colors"]
	var covers: PackedVector2Array = d["covers"]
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
		if minf(normals[i].y, minf(normals[j].y, normals[k].y)) < 0.8 or _drowned(verts[i], out):
			continue
		if covers[i].x > 0.5: # none under a roof, where the ground's shader lays earth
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
	# The same tufts three times over, in the three shapes of blade, each shown at its own distance by the
	# engine. One list given a new shape as the player came and went had the engine fetch every tuft back
	# from the card to find its bounds again: up to 17 ms of a frame, some two dozen times a minute's walk.
	# The lists are small (a few hundred tufts a chunk); it is the blades that are many.
	var across: float = terrain.chunk_size()
	var bounds := AABB(_chunk_middle(c) - Vector3.ONE * (across * 0.5 + 2.0), Vector3.ONE * (across + 4.0))
	var g: MultiMeshInstance3D = null
	for shape in [2, 1, 0]:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = tufts[shape]
		mm.instance_count = buffer.size() / 16
		mm.buffer = buffer
		mm.custom_aabb = bounds
		var one := MultiMeshInstance3D.new()
		one.multimesh = mm
		one.material_override = grass_material
		one.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# Out of the bounce light's reckoning: it goes over everything in it again as the player moves, and half a
		# million blades made every few steps a slow frame. The ground under them is what light bounces off.
		one.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		one.visibility_range_begin = [0.0, GRASS_FINE, GRASS_PLAIN][shape]
		one.visibility_range_end = [GRASS_FINE, GRASS_PLAIN, GRASS_FAR][shape]
		if g == null:
			g = one
			add_child(g)
		else:
			g.add_child(one) # goes when the first goes
	grass[c] = g
	blades += g.multimesh.instance_count * 30
	_thin(g, _chunk_middle(c).distance_to(pos))

func _thin(g: MultiMeshInstance3D, far: float) -> void:
	# Fewer tufts further off, and only when it has changed enough to see: each change is the renderer's to take in.
	var share := lerpf(1.0, GRASS_THIN, clampf((far - GRASS_FULL) / (GRASS_FAR - GRASS_FULL), 0.0, 1.0))
	var all := g.multimesh.instance_count
	var many := int(all * share)
	var shown := g.multimesh.visible_instance_count
	if shown < 0 or absi(many - shown) * 25 > all or (many == all and shown != many):
		g.multimesh.visible_instance_count = many
		for one: MultiMeshInstance3D in g.get_children():
			one.multimesh.visible_instance_count = many

func _tend_grass(delta: float) -> void:
	# Grass comes and goes with distance, a chunk a look so it never costs a frame.
	grass_wait -= delta
	if grass_wait > 0.0 or _making():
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
		if not surfaces.has(next) and not _spare(1.5):
			grass_wait = 0.0 # its surface is to be worked out again, and this frame has done enough
			return
		var d: Dictionary = _surface(next)
		if d.is_empty():
			meshes[next].set_meta("bare", true)
		else:
			_grow_grass(next, d)

# ---- plants and rocks ----

func _make_plants() -> void:
	var leaf := load("res://scripts/terrain_leaf.gdshader")
	for kind in PLANTS:
		var meshes_of: Array[ArrayMesh] = []
		var plainer: Array[ArrayMesh] = []
		if kind[0] == "wildflower":
			for f in FLOWERS.size():
				meshes_of.append(_make_flower(f))
		var path := "%s%s/%s.gltf" % [MODELS, kind[0], kind[0]]
		if ResourceLoader.exists(path):
			var set_of: Node = load(path).instantiate()
			for part: MeshInstance3D in set_of.find_children("*", "MeshInstance3D", true, false):
				var wanted: bool = kind[1] == ""
				for word in String(kind[1]).split(",", false):
					wanted = wanted or word in String(part.name)
				if wanted:
					meshes_of.append(_lighter(part.mesh, kind[10], null if kind[11] else leaf))
					if not kind[11] and kind[8] >= 40.0:
						plainer.append(_lighter(part.mesh, kind[10] / 3, leaf))
			set_of.free()
		plant_kinds.append(meshes_of)
		plant_plain.append(plainer)

func _make_flower(which: int) -> ArrayMesh:
	# A clump of a few stems, each with a leaf or two and a head of petals round a middle: daisies, buttercups,
	# knapweed, poppies. Half a metre and more, so the heads stand clear of all but the tallest grass.
	var look: Array = FLOWERS[which]
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var green := Color(0.30, 0.43, 0.18, 0.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9100 + which
	for s in 5:
		var a := rng.randf() * TAU
		var foot := Vector3(cos(a), 0.0, sin(a)) * rng.randf_range(0.02, 0.16)
		var tall := rng.randf_range(0.42, 0.72)
		var lean := Vector3(cos(a), 0.0, sin(a)) * rng.randf_range(0.03, 0.14)
		var top := foot + lean + Vector3.UP * tall
		# The stem: two thin leaves of it crossed, so it is seen from any side.
		for turn in 2:
			var across := Vector3(cos(a + turn * PI * 0.5), 0.0, sin(a + turn * PI * 0.5)) * 0.0035
			var first := verts.size()
			for v in [foot - across, foot + across, top - across, top + across]:
				verts.append(v)
				normals.append(Vector3.UP)
				colors.append(green)
			indices.append_array([first, first + 2, first + 1, first + 1, first + 2, first + 3])
		# A leaf low on the stem.
		var leaf_at := foot.lerp(top, rng.randf_range(0.15, 0.4))
		var out := Vector3(cos(a + 2.0), 0.0, sin(a + 2.0))
		var first_leaf := verts.size()
		for v in [leaf_at, leaf_at + out * 0.05 + Vector3(-out.z, 0.0, out.x) * 0.012 + Vector3.UP * 0.03, leaf_at + out * 0.05 - Vector3(-out.z, 0.0, out.x) * 0.012 + Vector3.UP * 0.03, leaf_at + out * 0.11 + Vector3.UP * 0.035]:
			verts.append(v)
			normals.append(Vector3.UP)
			colors.append(green)
		indices.append_array([first_leaf, first_leaf + 1, first_leaf + 2, first_leaf + 1, first_leaf + 3, first_leaf + 2])
		# The head, tipped a little the way the stem leans and towards the sky.
		var face := (Vector3.UP + lean.normalized() * 0.55).normalized()
		var u := face.cross(Vector3(0.3, 0.1, 0.9)).normalized()
		var w := face.cross(u)
		var many: int = look[2]
		var long: float = look[3] * rng.randf_range(0.85, 1.15)
		var wide := minf(long * 0.5, long * 3.0 / many)
		var middle := long * (0.32 if many > 6 else 0.2)
		for k in many:
			var t := TAU * k / many + rng.randf() * 0.2
			var dir := u * cos(t) + w * sin(t)
			var side := face.cross(dir)
			var cup := face * long * (0.22 if many <= 6 else 0.05)
			var tint: Color = look[0] * rng.randf_range(0.88, 1.06)
			tint.a = 1.0
			var first := verts.size()
			for v in [top + dir * middle * 0.5, top + dir * long * 0.6 + side * wide + cup * 0.6, top + dir * long * 0.6 - side * wide + cup * 0.6, top + dir * long + cup]:
				verts.append(v)
				normals.append((face + dir * 0.4).normalized())
				colors.append(tint)
			indices.append_array([first, first + 1, first + 2, first + 1, first + 3, first + 2])
		# The middle: a low cone.
		var heart: Color = look[1]
		heart.a = 0.0
		var first_mid := verts.size()
		verts.append(top + face * middle * 0.45)
		normals.append(face)
		colors.append(heart)
		for k in 6:
			var t := TAU * k / 6.0
			verts.append(top + (u * cos(t) + w * sin(t)) * middle)
			normals.append((face + u * cos(t) + w * sin(t)).normalized())
			colors.append(heart * 0.8)
		for k in 6:
			indices.append_array([first_mid, first_mid + 1 + k, first_mid + 1 + (k + 1) % 6])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var m := ShaderMaterial.new()
	m.shader = load("res://scripts/terrain_flower.gdshader")
	mesh.surface_set_material(0, m)
	return mesh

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
		out.surface_set_material(i, _clouded(from.surface_get_material(i)))
	return out

var clouded := {}

func _clouded(skin: Material) -> Material:
	# A model's own material done again as a shader of ours, with the clouds' shadows in it: the stones stayed
	# lit when a shadow went over everything round them.
	if not skin is BaseMaterial3D:
		return skin
	if clouded.has(skin):
		return clouded[skin]
	clouded[skin] = skin
	var m := skin as BaseMaterial3D
	# Only the plain case is taken over: a picture for colour and one for bumps, nothing see-through or glowing.
	if m.albedo_texture == null or m.normal_texture == null or m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or m.emission_enabled or m.metallic > 0.01:
		return skin
	var made := ShaderMaterial.new()
	made.shader = load("res://scripts/terrain_stone.gdshader")
	made.set_shader_parameter("tint", m.albedo_color)
	made.set_shader_parameter("colour_map", m.albedo_texture)
	made.set_shader_parameter("normal_map", m.normal_texture)
	made.set_shader_parameter("bumps", m.normal_scale)
	made.set_shader_parameter("rough", m.roughness)
	if m.roughness_texture != null:
		made.set_shader_parameter("rough_map", m.roughness_texture)
		made.set_shader_parameter("creased", 1.0 if m.ao_enabled and m.ao_texture == m.roughness_texture else 0.0)
	clouded[skin] = made
	return made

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
	var crowns: PackedVector4Array = out.get("crowns", PackedVector4Array())
	for k in PLANTS.size():
		found.append(PackedFloat32Array())
	for t in range(0, indices.size(), 3):
		var i := indices[t]
		var at := (verts[i] + verts[indices[t + 1]] + verts[indices[t + 2]]) / 3.0
		var n := normals[i]
		if n.y < 0.72:
			continue
		var roll := _scatter(at, 61) # one thing at most to a triangle
		if roll > 0.25:
			continue
		# How far under the crowns of trees this is: ferns and bushes keep to the shade, flowers to the open.
		var shade := 0.0
		for crown in crowns:
			var off := Vector2(at.x - crown.x, at.z - crown.y).length_squared() / (crown.z * crown.z)
			if off < 1.0:
				shade += (1.0 - off) * (1.0 - off * 0.5)
		shade = minf(shade, 1.0)
		for k in PLANTS.size():
			var kind: Array = PLANTS[k]
			roll -= kind[3] * (lerpf(0.5, 3.4, shade) if k == 2 else lerpf(1.0, 2.2, shade) if k == 3 else lerpf(1.0, 0.12, shade) if k < 2 or k == WILD else 1.0)
			if roll >= 0.0:
				continue
			var turf := colors[i].r
			if (kind[2] == 0 and turf < 0.75) or (not kind[11] and _drowned(at, out)): # stones lie in the shallows too
				break
			# Kinds keep to patches of their own.
			if _patch(at.x * 0.09 + k * 17.3, at.z * 0.09 - k * 9.1) * 0.75 + _patch(at.x * 0.4 + k * 5.0, at.z * 0.4) * 0.25 < 1.0 - (kind[4] + (shade * 0.35 if k == 2 else 0.0)) * 1.15:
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
			# Seen a long way, a leafy plant is drawn with a third of its leaves past the first few strides.
			var plainer: Array = plant_plain[k]
			if which < plainer.size():
				var far_mm := MultiMesh.new()
				far_mm.transform_format = MultiMesh.TRANSFORM_3D
				far_mm.mesh = plainer[which]
				far_mm.instance_count = mm.instance_count
				far_mm.buffer = halves[h]
				var far_g := MultiMeshInstance3D.new()
				far_g.multimesh = far_mm
				far_g.cast_shadow = g.cast_shadow
				far_g.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
				far_g.visibility_range_begin = PLANT_NEAR
				far_g.visibility_range_begin_margin = 3.0
				far_g.visibility_range_end = float(kind[8])
				far_g.visibility_range_end_margin = 4.0
				g.visibility_range_end = PLANT_NEAR
				g.visibility_range_end_margin = 3.0
				add_child(far_g)
				nodes.append(far_g)
			if kind[11]:
				var box: AABB = mm.mesh.get_aabb()
				var b: PackedFloat32Array = halves[h]
				for i in mm.instance_count:
					# Read out of the list itself: asking the MultiMesh for each is a question to the renderer.
					var o := i * 12
					var place := Transform3D(Basis(Vector3(b[o], b[o + 4], b[o + 8]), Vector3(b[o + 1], b[o + 5], b[o + 9]), Vector3(b[o + 2], b[o + 6], b[o + 10])), Vector3(b[o + 3], b[o + 7], b[o + 11]))
					var size := place.basis.x.length()
					var middle := place * box.get_center()
					rocks.append(Vector4(middle.x, middle.y + box.size.y * size * 0.4, middle.z, minf(box.size.x, box.size.z) * size * 0.42))
	plants[c] = nodes
	if not rocks.is_empty():
		stones_at[c] = rocks
	stones_changed += 1

## What stood on ground that has just gone from under it is taken away with the ground, there and then. The
## chunk's plants are all set again soon after (`plants_old`), but with digging going on that is seconds away,
## and until then ferns and stones hung in the air over the hole.
func _prune_plants(c: Vector3i) -> void:
	for g: MultiMeshInstance3D in plants.get(c, []):
		var mm := g.multimesh
		var b := mm.buffer
		var cut := false
		for i in mm.instance_count:
			var o := i * 12
			if b[o] == 0.0 and b[o + 5] == 0.0 and b[o + 10] == 0.0 and b[o + 1] == 0.0:
				continue
			var t: float = terrain.raycast(Vector3(b[o + 3], b[o + 7] + 0.8, b[o + 11]), Vector3.DOWN, 2.0)
			if t < 0.0 or t > 1.1: # 0.8 where it stands as it was set; sunk a hand or more, the ground has gone
				for k in [0, 1, 2, 4, 5, 6, 8, 9, 10]:
					b[o + k] = 0.0
				cut = true
		if cut:
			mm.buffer = b

func _uproot(c: Vector3i) -> void:
	for g in plants.get(c, []):
		g.queue_free()
	plants.erase(c)
	plants_old.erase(c)
	if stones_at.erase(c):
		stones_changed += 1

const CANOPY := 384               # how far across the canopy map is, in units of ground and in dots
var canopy_map: ImageTexture
var canopy_wait := 0.0
var canopy_seen := -1
var canopy_mid := Vector2(INF, INF)

func _tend_canopy(delta: float) -> void:
	# Where the crowns of the trees round the player stand, for the ground (leaf litter, less of the sky's
	# light), the grass (little grows in shade) to read: made again when trees come, go or are felled, and
	# when the player has walked far enough that its edge is getting near.
	canopy_wait -= delta
	if canopy_wait > 0.0 or trees == null:
		return
	canopy_wait = 1.0
	var here := Vector2(pos.x, pos.z)
	if trees.changed == canopy_seen and here.distance_to(canopy_mid) < 48.0:
		return
	canopy_seen = trees.changed
	canopy_mid = here
	var corner := (here - Vector2.ONE * CANOPY * 0.5).floor()
	var dots: PackedByteArray = terrain.canopy(trees.crowns(), corner.x, corner.y, CANOPY)
	var picture := Image.create_from_data(CANOPY, CANOPY, false, Image.FORMAT_R8, dots)
	if canopy_map == null:
		canopy_map = ImageTexture.create_from_image(picture)
		RenderingServer.global_shader_parameter_set("canopy_map", canopy_map)
	else:
		canopy_map.update(picture)
	RenderingServer.global_shader_parameter_set("canopy_at", Vector3(corner.x, corner.y, CANOPY))

const STONES := 512               # dots across the stone map, four to a unit of ground
var stone_map: ImageTexture
var noise_map: ImageTexture
var stones_changed := 0
var stones_seen := -1
var stones_mid := Vector2(INF, INF)
var stones_wait := 0.0

func _tend_stones(delta: float) -> void:
	# Where stones lie near the player, for the ground and the grass to be dark at their feet: made again when
	# stones come or go and when the player has walked a way.
	stones_wait -= delta
	if stones_wait > 0.0:
		return
	stones_wait = 1.0
	var here := Vector2(pos.x, pos.z)
	if stones_changed == stones_seen and here.distance_to(stones_mid) < 24.0:
		return
	stones_seen = stones_changed
	stones_mid = here
	var span := STONES / 4.0
	var corner := (here - Vector2.ONE * span * 0.5).floor()
	# The map is the canopy's kind, made four times as fine: so everything is given it four times its size.
	var blobs := PackedVector4Array()
	for rocks: Array in stones_at.values():
		for rock: Vector4 in rocks:
			if absf(rock.x - here.x) < span * 0.5 + 4.0 and absf(rock.z - here.y) < span * 0.5 + 4.0 and absf(rock.y - pos.y) < 40.0:
				blobs.append(Vector4(rock.x * 4.0, rock.z * 4.0, (rock.w * 2.3 + 0.3) * 4.0, 1.0))
	var dots: PackedByteArray = terrain.canopy(blobs, corner.x * 4.0, corner.y * 4.0, STONES)
	var picture := Image.create_from_data(STONES, STONES, false, Image.FORMAT_R8, dots)
	if stone_map == null:
		stone_map = ImageTexture.create_from_image(picture)
		RenderingServer.global_shader_parameter_set("stone_map", stone_map)
	else:
		stone_map.update(picture)
	RenderingServer.global_shader_parameter_set("stone_at", Vector3(corner.x, corner.y, span))

func _tend_plants(delta: float) -> void:
	# The nearest chunk that has none yet, or whose ground has changed.
	plant_wait -= delta
	# One place among the jobs is the plants' own: with ground on the move all the time (a long dig, slumping) the
	# grass and coarser ground being made again took every one, and the plants beyond what stood at the start
	# never came.
	if plant_wait > 0.0 or _making() or (jobs.size() >= JOBS_MOST and not planting.is_empty()) or jobs.size() > JOBS_MOST:
		return
	plant_wait = 0.05
	var best := PLANTS_FAR * 2.0
	var next = null
	var across: float = terrain.chunk_size()
	var from: Vector3 = pos - Vector3.ONE * across * 0.5
	# Turn about: the nearest that needs it, then the nearest that has none at all. Ground on the move near the
	# player (a long dig, slumping) kept its own chunks for ever the nearest wanting their plants set again, and
	# those further off that had never had any went without.
	plant_turn = not plant_turn
	for c in meshes:
		if planting.has(c) or (plants.has(c) and not plants_old.has(c)):
			continue
		var far := (Vector3(c) * across).distance_to(from)
		if far >= PLANTS_FAR:
			continue
		if plant_turn and plants.has(c):
			far += PLANTS_FAR
		if far < best:
			best = far
			next = c
	if next == null:
		return
	if not surfaces.has(next) and not _spare(1.5):
		plant_wait = 0.0
		plant_turn = not plant_turn
		return
	plants_old.erase(next)
	var d: Dictionary = _surface(next)
	if d.is_empty():
		_set_plants(next, PLANTS.map(func(_k: Array) -> PackedFloat32Array: return PackedFloat32Array()))
		return
	planting[next] = true
	var out := _with_shore({"crowns": trees.crowns_near(Vector2i(next.x, next.z)) if trees != null else PackedVector4Array()})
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
	if trees != null:
		trees.trunks_near(pos, near)
	return near

# ---- holding the frame rate ----

func _gov_dots() -> float:
	# The dots the picture is made of: the window's own size. (Not the viewport texture's `get_size`, which is
	# in the stretched canvas's units and reads 1.5 times too big each way in a 1920x1080 window; a whole
	# day's timings were written down as "2880x1620" on its word.)
	var dots := Vector2(get_window().size)
	return maxf(dots.x * dots.y, 1.0)

func _gov_top() -> float:
	# The most of the window worth drawing. On a Mac with a fine screen and a plain one, a window on the plain
	# one is still made of the fine one's dots (3840x2100 on a 1920x1080 monitor) and the system shrinks it to
	# fit: anything drawn past half each way is thrown away there, and so is sharpening up to it, which cost
	# 2.8 ms a frame for nothing.
	var finest := DisplayServer.screen_get_max_scale()
	return clampf(DisplayServer.screen_get_scale(DisplayServer.window_get_current_screen()) / finest, 0.25, 1.0) if finest > 0.0 else 1.0

func _gov_start() -> float:
	return clampf(snappedf(sqrt((2.1e6 if lite else 0.85e6) / _gov_dots()), 0.01), _gov_floor(), _gov_top()) # what this machine holds at 60

func _gov_floor() -> float:
	# No coarser than about 0.6 million dots, or half the window each way if that is less: on the whole of a
	# 2880x1740 screen half each way is still 1.25 million, and too many for this machine at 60.
	return minf(clampf(sqrt((1.2e6 if lite else 0.6e6) / _gov_dots()), 0.25, 0.5), _gov_top())

func _govern(delta: float) -> void:
	# The 3D view is drawn at as much of the window's resolution as keeps the game smooth on this machine and
	# sharpened up to size; the help and the dot stay at full size. As main.gd's does it: down at once, by as
	# much as the frame rate says is wanted, back up a step only after it has run well for a while.
	# Not while a pile of ground is being made (a new place, the first minute): those frames are late whatever
	# size is drawn, and going by them left the whole screen drawn small with 85 frames a second in hand.
	if not governed or _making() or queue.size() > MESH_RUSH:
		gov_t = 0.0
		gov_n = 0
		return
	# Changing the size is itself a few slow frames (new pictures to draw into): a step down at 108 s was
	# followed a second later by another of 0.12, for the stumble the first one made. Nothing is gone by for a
	# moment after a change.
	if gov_settle > 0.0:
		gov_settle -= delta
		gov_t = 0.0
		gov_n = 0
		gov_worst = 0.0
		return
	gov_t += delta
	gov_n += 1
	gov_worst = maxf(gov_worst, delta)
	# Frames that missed the screen's beat, counted over twenty seconds (see below).
	gov_late_t += delta
	gov_late_n += 1
	gov_clean += delta
	if delta > 1.25 / maxf(DisplayServer.screen_get_refresh_rate(), 30.0):
		gov_late += 1
		gov_clean = 0.0
		# A step up with the sync on is a trial (60 a second says nothing of what is in hand): two beats missed
		# in the second after it and it is taken back at once, not after a second or two of stumbling.
		if gov_trial > 0:
			gov_trial_late += 1
			if gov_trial_late >= 2:
				gov_trial = 0
				_draw_at(maxf(_gov_floor(), gov_scale - 0.05))
				gov_hold = minf(gov_hold * 2.0, 600.0)
				gov_cap = gov_scale
				gov_cap_for = gov_hold
				gov_wait = 4.0
				gov_t = 0.0
				gov_n = 0
				return
	gov_trial = maxi(gov_trial - 1, 0)
	if gov_t < 1.0:
		return
	var fps := gov_n / gov_t
	# One frame that stopped (the system busy with something else, a pile of ground landing) is not the picture
	# being too much to draw, and drawing less does nothing for it: a single 61 ms frame in a second of 16 ms
	# ones took the size down a step for ten minutes. So the second's worst frame is left out of the count.
	if gov_n > 10:
		fps = (gov_n - 1) / maxf(gov_t - gov_worst, 0.001)
	gov_worst = 0.0
	# When the picture is not being shown (the window is behind another, or on another desktop: the system says
	# so, or the game is held to the screen's beat and yet runs well past it) frames cost nothing and say nothing. Going by them took the
	# size drawn to nearly the whole screen's, to stumble when the window came back.
	var synced := DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED
	if not DisplayServer.window_can_draw() or (synced and fps > DisplayServer.screen_get_refresh_rate() * 1.08):
		gov_t = 0.0
		gov_n = 0
		gov_unseen += 1
		return
	gov_cap_for = maxf(0.0, gov_cap_for - gov_t)
	gov_up_ago += gov_t
	var least := _gov_floor()
	# A window made bigger or put on the whole screen starts again from what its size calls for.
	var top := _gov_top()
	if absf(_gov_dots() - gov_dots) > gov_dots * 0.2 or absf(top - gov_top) > 0.01: # or moved to another screen
		gov_dots = _gov_dots()
		gov_top = top
		gov_steady = 0
		gov_hold = 60.0
		_draw_at(minf(gov_scale, _gov_start()))
	if fps < 57.0 and gov_scale > least: # one frame in twenty late is seen
		_draw_at(maxf(least, gov_scale - clampf(gov_scale * (1.0 - sqrt(fps / 60.0)), 0.05, 0.25)))
		# Sent down straight after a step up, that step was one too many: it is left alone twice as long each time
		# (to ten minutes), so the game settles a step under what the machine can just hold, with that much in
		# hand, and does not try the edge again every minute and stumble there. Sent down for some other reason
		# (a storm, a crowd), it tries again after the usual minute.
		gov_hold = minf(gov_hold * 2.0, 600.0) if gov_up_ago < 20.0 else 60.0
		gov_cap = gov_scale
		gov_cap_for = gov_hold
		gov_wait = 4.0
	elif fps > 58.0:
		gov_wait -= gov_t
		if fps > 70.0 and gov_scale < top and not synced:
			# A long way clear: whatever sent it down is over. Up at once, and no waiting out the minute.
			gov_cap_for = 0.0
			gov_hold = 60.0
			_draw_at(minf(top, gov_scale + 0.05))
			gov_wait = 2.0
		elif gov_wait <= 0.0 and gov_scale < top and (gov_cap_for <= 0.0 or gov_scale + 0.05 <= gov_cap + 0.001) and (not synced or gov_clean > CLEAN_FOR):
			_draw_at(minf(top, gov_scale + 0.05))
			gov_wait = 4.0
			gov_up_ago = 0.0
			if synced:
				gov_trial = 75
				gov_trial_late = 0
				gov_clean = 0.0 # one step for each such spell, not two in a row
	# Sixty a second on average is not yet steady: at the edge one frame in seventy-five missed the beat (three
	# five-minute runs on a 1920x1080 monitor at its every dot: 43, 205 and 193 late of 15,300), which is seen.
	# So with the sync on, more than one frame in 150 late over twenty seconds sends it a small step down, to
	# stay there ten minutes. But some screens miss beats whatever is drawn (this Mac's own, with an empty
	# scene, 6 to 18 in a hundred): if the step did not halve the misses it is taken back, and lateness is not
	# gone by again on that screen.
	if synced and gov_late_t >= 20.0:
		var share := float(gov_late) / maxf(gov_late_n, 1.0)
		if gov_steady == 1:
			if share > gov_late_was * 0.5:
				_draw_at(minf(top, gov_scale + STEADY_STEP))
				gov_steady = -1
				gov_cap_for = 0.0
			else:
				gov_steady = 0
		elif gov_steady == 0 and share > 1.0 / 400.0 and gov_scale > least and fps >= 57.0:
			gov_late_was = share
			gov_steady = 1
			_draw_at(maxf(least, gov_scale - STEADY_STEP))
			gov_cap = gov_scale
			gov_cap_for = 600.0
		gov_late_t = 0.0
		gov_late_n = 0
		gov_late = 0
	elif not synced:
		gov_late_t = 0.0
		gov_late_n = 0
		gov_late = 0
	gov_t = 0.0
	gov_n = 0

# A little under the whole picture it is only smoothed up to size, not sharpened: Apple's sharpener costs about
# 1.1 ms a frame at 1920x1080, which is more than drawing a tenth less each way saves beside it (switched
# within one run: the whole 19.1 ms, 0.90 sharpened 18.5, 0.90 smoothed 17.4, 0.83 smoothed 16.7). So down to
# SMOOTH_FROM it is smoothed, and the next size down is SHARP_TO, sharpened, the first at which sharpening
# costs less than the last smoothed size: nothing is drawn in between, where less would cost more.
const SMOOTH_FROM := 0.85
const SHARP_TO := 0.75

func _draw_at(share: float) -> void:
	var top := _gov_top()
	if top > 0.99 and share < SMOOTH_FROM - 0.001 and share > SHARP_TO + 0.001:
		# (Coming down, the last smoothed size is tried first: 0.88 less a twentieth went straight to 0.75.)
		share = SMOOTH_FROM if share > gov_scale or gov_scale > SMOOTH_FROM + 0.001 else SHARP_TO
	if absf(share - gov_scale) > 0.001:
		gov_settle = 1.5
	gov_scale = share
	var vp := get_viewport()
	# Sharpened up to size by the machine's own scaler where there is one (Apple's is a little quicker than FSR
	# and as good; its temporal one is far slower at this size).
	var sharpen := Viewport.SCALING_3D_MODE_METALFX_SPATIAL if RenderingServer.get_current_rendering_driver_name() == "metal" else Viewport.SCALING_3D_MODE_FSR
	# (Never on a screen that shows the window shrunk: see `_gov_top`.)
	vp.scaling_3d_mode = sharpen if share < SMOOTH_FROM - 0.001 and top > 0.99 else Viewport.SCALING_3D_MODE_BILINEAR
	vp.scaling_3d_scale = share
	# Drawn small and sharpened up, pictures are read as for the size shown, not the size drawn, or the ground
	# and the bark go soft with the rest.
	vp.texture_mipmap_bias = clampf(log(share / top) / log(2.0), -1.0, 0.0)
	vp.fsr_sharpness = 0.2
	vp.msaa_3d = Viewport.MSAA_DISABLED # over this much grass it cost more than anything else in the picture
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA

# ---- input ----

func _unhandled_input(event: InputEvent) -> void:
	if hands_off:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		yaw -= event.relative.x * 0.0024
		pitch = clampf(pitch - event.relative.y * 0.0024, -1.5, 1.5)
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		# With the mouse let go (Esc) the buttons along the bottom are pressed with it.
		var asked: String = hud.button_at(event.position)
		if asked != "":
			_hud_button(asked)
			return
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		act_wait = 0.4 # the click that takes the mouse does not dig
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_ESCAPE when typing:
				_chat(false)
			KEY_ESCAPE when chart != null and chart.visible:
				_chart_open(false)
			KEY_ENTER, KEY_KP_ENTER when online and not typing:
				_chat(true)
			KEY_ENTER, KEY_KP_ENTER when not typing:
				dig_note = "Nobody to hear: playing alone. Join a server to talk"
				dig_note_for = 3.0
			KEY_ESCAPE:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			KEY_V:
				third_person = not third_person
			KEY_L:
				lamp.visible = not lamp.visible
				lamp_by_hand = true
			KEY_G:
				env.sdfgi_enabled = not env.sdfgi_enabled
			KEY_F:
				mist_on = not mist_on
				_air()
			KEY_C:
				env.adjustment_enabled = not env.adjustment_enabled
				finish.visible = env.adjustment_enabled and finish_3d == null
				if finish_3d != null:
					finish_3d.visible = env.adjustment_enabled
			KEY_X:
				eyes.auto_exposure_enabled = not eyes.auto_exposure_enabled
			KEY_N:
				camera_motion = not camera_motion
			KEY_T when not online: # in a world a server keeps, the weather is the server's
				weather_next()
			KEY_K when not online: # and the hour
				day_runs = not day_runs
			KEY_M when chart != null:
				_chart_open(not chart.visible)
			KEY_P:
				sound_on = not sound_on
			KEY_B:
				_hud_button("normal" if building else "build")
			KEY_Q when building:
				_hud_button("flatten")
			KEY_Z when building:
				_hud_button("smooth")
			KEY_E when building:
				_hud_button("lay")
			KEY_F9:
				_hud_button("castle")
			KEY_J when not online: # boulders are not shared yet
				throw_boulder(_eye() + _look() * 1.2, _look() * THROW + vel, randf_range(0.3, 0.65))
				body.act(TerrainFigure.THROW)
			KEY_R:
				governed = not governed
				_draw_at(1.0)
			KEY_F3:
				toon.visible = not toon.visible
				toon_copy.visible = toon.visible
				dig_note = "Drawn: F3 for the world as it is" if toon.visible else "As it is"
				dig_note_for = 2.5
			KEY_F12, KEY_F4:
				_take_picture()
			KEY_F1:
				help.visible = not help.visible
			KEY_F2:
				credits.visible = not credits.visible
			KEY_TAB:
				hud.making_open = not hud.making_open
				trading = false
				wardrobe = 0
				# Its rows are pressed with the mouse, or by their keys.
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if hud.making_open else Input.MOUSE_MODE_CAPTURED
			KEY_O:
				# The clothes that are come by, a page at a time, and then away.
				wardrobe = (wardrobe + 1) % (ceili(float(TerrainFigure.OWNED.size()) / WARDROBE_ROWS) + 1)
				trading = false
				hud.making_open = wardrobe > 0
			KEY_H:
				# Something done to be seen: H for a page of them (H again for the next), then its number.
				# (Moving off ends it.)
				var pages := int(ceil(TerrainFigure.EMOTES.size() / 9.0))
				emote_page = (emote_page + 1) % (pages + 1)
				_emote_note()
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9 when emote_page > 0:
				var which: int = (emote_page - 1) * 9 + event.physical_keycode - KEY_1
				emote_page = 0
				dig_note_for = 0.0
				if which < TerrainFigure.EMOTES.size():
					body.emote(which + 1)
					# Seen from outside, or it is done for nobody.
					third_person = true
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9 when hud.making_open and wardrobe > 0:
				_wear((wardrobe - 1) * WARDROBE_ROWS + event.physical_keycode - KEY_1)
			KEY_Y when _by_trader():
				wardrobe = 0
				trading = not trading
				hud.making_open = trading
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9 when hud.making_open and trading:
				_trade(event.physical_keycode - KEY_1)
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9 when hud.making_open:
				_make(event.physical_keycode - KEY_1)
			KEY_0 when hud.making_open and trading:
				_trade(9)
			KEY_0, KEY_MINUS, KEY_EQUAL when hud.making_open and not trading and wardrobe == 0:
				_make(9 + [KEY_0, KEY_MINUS, KEY_EQUAL].find(event.physical_keycode))
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9:
				building = true
				_take(event.physical_keycode - KEY_1)
			KEY_SLASH:
				turned = not turned
				dig_note = "Blocks laid across the grid" if turned else "Blocks laid along the grid"
				dig_note_for = 2.0
			KEY_0:
				building = true
				_take(1) # brick
			KEY_MINUS:
				building = true
				_take(2) # timber
			KEY_BRACKETLEFT:
				brush = maxf(brush - 0.25, 0.5)
			KEY_BRACKETRIGHT:
				brush = minf(brush + 0.25, 6.0)

## Opens the map over the whole screen, where the player is, or shuts it: the mouse is let go for it and taken
## back after if it was taken before.
func _chart_open(open: bool) -> void:
	if open == chart.visible:
		return
	chart.visible = open
	if open:
		chart_held = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		chart.open_at(Vector2(pos.x, pos.z))
	elif chart_held:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		act_wait = 0.4

## The maps, each frame: pictures that have been drawn are taken up, and both are told where everybody is.
func _charts() -> void:
	if chart == null:
		return
	while true:
		var d: Dictionary = terrain.chart_take()
		if d.is_empty():
			break
		if d["id"] == TerrainMap.WHOLE:
			var pics := TerrainMap.pictures(d)
			for c: TerrainMap in [chart, chart_small]:
				c.whole(pics, float(d["span"]) / float(d["n"]))
			chart.tops = d["tops"]
			chart.lakes = d["lakes"]
		elif d["id"] == chart_small.id:
			chart_small.nearer(d)
		else:
			chart.nearer(d)
	var others: Array = []
	for id in people:
		var who: Node3D = people[id]
		others.append({"at": Vector2(who.position.x, who.position.z), "name": (who.get_node("Name") as Label3D).text})
	for c: TerrainMap in [chart, chart_small]:
		c.me = Vector2(pos.x, pos.z)
		c.facing = yaw
		c.people = others
		c.trader = Vector2(trader.position.x, trader.position.z) if trader != null else Vector2.INF
		if c.visible:
			c.tend(terrain)
	chart_small.visible = not chart.visible and not help.visible

func _active() -> bool:
	# Walking needs only the window in front; looking about and digging need the mouse taken.
	# (And nobody walks off on the letters of what they are saying.)
	return (always_active or get_window().has_focus()) and not typing

## What there is to do, in the order a newcomer comes to it. Each is done or not by what the kit and the bag
## already say (so it is the same alone and joined, and kept with them): `done` given the kit (`terrain.kit()`)
## and what is carried; `share`, for those that are a matter of how much, how far along.
const TODO := [
	{"name": "Dig", "how": "Press 1 for the pick, then hold the left button on the ground."},
	{"name": "Lay ten blocks", "how": "Press 2 for bricks: each click lays one where the outline is. Right click takes one out."},
	{"name": "Fell a tree", "how": "With the pick in hand (1), strike a tree until it comes down, and walk over its wood."},
	{"name": "Saw timber", "how": "Tab opens what can be made: press Timber."},
	{"name": "Carry 20 rock", "how": "Dig down through the soil: rock is under it."},
	{"name": "Cut bricks from rock", "how": "Tab, then Bricks. Stone ones, that no rain will ever soften."},
	{"name": "Make a stone pick", "how": "Tab, then Stone pick: it digs a quarter quicker."},
	{"name": "Make a stone axe", "how": "Tab, then Stone axe: a tree falls in two thirds of the blows."},
	{"name": "Find bronze and coal", "how": "Seams lie in the rock, coal some 9 down and bronze 16. A miner of level 1 feels coal under their feet (bottom right), of level 2 bronze. Carry 3 bronze and a coal."},
	{"name": "Make a bronze pick", "how": "Tab, then Bronze pick: 5 bronze, 2 coal, 2 wood."},
	{"name": "Sell ore to the trader", "how": "The trader is the gold mark on the compass. Y, standing by them, opens the trade."},
	{"name": "Be a miner of level 6", "how": "Every blow of the pick counts."},
	{"name": "Make a diamond pick", "how": "Diamonds lie in pockets 40 and more down, under the mountains only (a miner of level 6 feels them); or the trader has them for 100 coin. 2 diamond, 4 bronze, 2 coal, 2 wood."},
]
var todo_was := -1

func _todo(kit: Dictionary) -> void:
	var skills: Array = kit["skills"]
	var recipes: Array = kit["recipes"]
	var known: Array = kit["known"]
	var bag: PackedFloat32Array = terrain.bag()
	var ever := func(r: int) -> bool: return r < recipes.size() and recipes[r]["ever"]
	var made_any := func(thing: int) -> bool: return thing < made.size() and made[thing] > 0
	var done := [
		skills[0]["done"] > 0,
		skills[2]["done"] >= 10,
		known[0]["known"],
		ever.call(0) or ever.call(9),
		known[1]["known"],
		ever.call(1) or ever.call(10),
		ever.call(7),
		ever.call(2),
		known[3]["known"],
		ever.call(3),
		bag[12] > 0.0 or ever.call(3) and skills[0]["level"] >= 6,
		skills[0]["level"] >= 6,
		ever.call(11),
	]
	var share := {1: skills[2]["done"] / 10.0, 4: bag[2] / 20.0, 11: skills[0]["done"] / 840.0}
	var at := done.find(false)
	if todo_was >= 0 and at != todo_was and todo_was < TODO.size() and done[todo_was]:
		hud.learned_head = "Done"
		hud.learned = TODO[todo_was]["name"]
		hud.learned_for = 4.0
	todo_was = at
	if at < 0:
		hud.todo = {}
		return
	hud.todo = {"name": TODO[at]["name"], "how": TODO[at]["how"], "at": at + 1, "of": TODO.size()}
	if share.has(at):
		hud.todo["share"] = share[at]

## Opens or shuts the line what is said is typed on.
func _chat(open: bool) -> void:
	typing = open
	hud.typing = open
	chat_box.visible = open
	if open:
		chat_box.text = ""
		chat_box.grab_focus()
	else:
		chat_box.release_focus()

func _chat_sent(words: String) -> void:
	if words.strip_edges() != "":
		terrain.say(words)
	_chat(false)

## Something was said: into the list of what has been, and over the head of whoever said it.
func _said(id: int, words: String) -> void:
	var who := "You" if not people.has(id) else ((people[id].get_node("Name") as Label3D).text)
	hud.talk.append({"who": who, "words": words, "age": 0.0, "mine": not people.has(id)})
	if hud.talk.size() > 40:
		hud.talk.remove_at(0)
	if people.has(id):
		var over := people[id].get_node("Says") as Label3D
		over.text = words if words.length() <= 60 else words.substr(0, 58) + "…"
		over.visible = true
		people[id].set_meta("said_for", 7.0)

func _look() -> Vector3:
	return Vector3(-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))

func _height() -> float:
	return CROUCH if crouching else STAND

func _eye() -> Vector3:
	return pos + Vector3.UP * (_height() - EYE_BELOW_TOP)

var block_ghost: MeshInstance3D
var turned := false              # blocks are laid an eighth of a turn round (/), for walls across the grid

func _block_ghost() -> void:
	# With brick or timber in hand, the edges of the block that a click would lay: building is exact work.
	var t := -1.0
	if fill_with >= 10 and building and using == LAY:
		t = terrain.raycast(_eye(), _look(), REACH)
	if t < 0.0:
		if block_ghost != null:
			block_ghost.visible = false
		return
	if block_ghost == null:
		var edges := ImmediateMesh.new()
		edges.surface_begin(Mesh.PRIMITIVE_LINES)
		for a in 8:
			for axis in 3:
				if a & (1 << axis) == 0:
					var b: int = a | (1 << axis)
					edges.surface_add_vertex(Vector3(a & 1, (a >> 1) & 1, (a >> 2) & 1) - Vector3(0.5, 0.5, 0.5))
					edges.surface_add_vertex(Vector3(b & 1, (b >> 1) & 1, (b >> 2) & 1) - Vector3(0.5, 0.5, 0.5))
		edges.surface_end()
		var look := StandardMaterial3D.new()
		look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		block_ghost = MeshInstance3D.new()
		block_ghost.mesh = edges
		block_ghost.material_override = look
		block_ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(block_ghost)
		# And the block itself, faintly: edges alone are lost against pale ground.
		var body_of := MeshInstance3D.new()
		body_of.mesh = BoxMesh.new()
		var glass := StandardMaterial3D.new()
		glass.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		glass.cull_mode = BaseMaterial3D.CULL_DISABLED
		body_of.material_override = glass
		body_of.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		block_ghost.add_child(body_of)
	var b: Dictionary = terrain.block_where(_eye() + _look() * t, _look(), brush, turned)
	var size: float = b["half"] * 2.0 + 0.04
	block_ghost.transform = Transform3D(Basis(Vector3.UP, PI * 0.25 if turned else 0.0) * Basis.from_scale(Vector3(size, size, size)), b["at"])
	# Pale when there is some to lay, red when the bag has none.
	var have: bool = online or terrain.bag()[fill_with] >= 0.5 or (fill_with == 10 and terrain.bag()[1] >= 4.0)
	# Red too where it would close on the builder, which nobody lays (alone or on a server): and said, at a
	# click, or it is a button that does nothing.
	var off: Vector3 = pos + Vector3.UP * _height() * 0.5 - b["at"]
	var wide: float = b["half"] * (1.42 if turned else 1.0) + 0.5
	var close_on: bool = absf(off.x) < wide and absf(off.z) < wide and absf(off.y) < b["half"] + _height() * 0.5
	# (Its edges only then: the eye is as good as inside it, and its faint body would be the whole screen.)
	(block_ghost.get_child(0) as MeshInstance3D).visible = not close_on
	if close_on:
		have = false
		if _lay_pressed():
			dig_note = "Too close: it would shut you in. Step back, or look further off"
			dig_note_for = 2.0
	var tint := Color(1.0, 0.9, 0.62) if have else Color(0.95, 0.25, 0.2)
	(block_ghost.material_override as StandardMaterial3D).albedo_color = Color(tint, 0.95)
	((block_ghost.get_child(0) as MeshInstance3D).material_override as StandardMaterial3D).albedo_color = Color(tint, 0.3)
	block_ghost.visible = true

## Whether the player is asking to lay what is in hand. The right button, or E, or a click with Option (Alt)
## held: a trackpad's two-finger click does not always come through as the right button while the game has the
## pointer, and a Mac has no other.
func _lay_pressed() -> bool:
	return building and using == LAY and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and not Input.is_physical_key_pressed(KEY_ALT)

## A button along the bottom, or its key: the mode, or a tool taken up (and put down for the pick if it was in use).
func _hud_button(what: String) -> void:
	match what:
		"normal":
			building = false
		"build":
			building = true
		"dig":
			_take(0)
		"lay":
			_take(0 if using == LAY else 1)
		"flatten":
			_take(0 if using == FLATTEN else 6)
		"smooth":
			_take(0 if using == SMOOTH else 7)
		"make", "map", "clothes":
			# As its key does.
			var press := InputEventKey.new()
			press.physical_keycode = {"make": KEY_TAB, "map": KEY_M, "clothes": KEY_O}[what]
			press.pressed = true
			_unhandled_input(press)
		_ when what.begins_with("slot:"):
			_take(int(what.trim_prefix("slot:")))
		_ when what.begins_with("row:"):
			# A row of whatever list is up: things to wear, the trader's, or what can be made.
			var row := int(what.trim_prefix("row:"))
			if wardrobe > 0:
				_wear((wardrobe - 1) * WARDROBE_ROWS + row)
			elif trading:
				_trade(row)
			else:
				_make(row)
		"castle":
			_castle()
	if what != "normal":
		building = true
	act_wait = maxf(act_wait, 0.25)

## What is being done to the ground this moment, as the server's keys have it (`_keys`): 128 dig, 256 lay,
## 512 smooth, 1024 flatten, 0 nothing.
func _doing() -> int:
	if not building or typing:
		return 0
	# The right button digs whatever is in hand (Option and a click, on a trackpad): what is laid wrong comes out.
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT) or (Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and Input.is_physical_key_pressed(KEY_ALT)):
		return 128
	if _lay_pressed():
		return 256
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE):
		return 512
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		return [128, 256, 1024, 512][using]
	return 0

## The ground a click would change is lit: a ring as wide as the tool reaches, where it is looked at. (Blocks
## have their own edges drawn, `_block_ghost`.)
func _aim() -> void:
	var at := Vector4(0.0, -10000.0, 0.0, 0.0)
	var flat := 0.0
	if building and not hands_off and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and not (using == LAY and fill_with >= 10):
		var from := _eye()
		var dir := _look()
		var t: float = terrain.raycast(from, dir, REACH)
		if t >= 0.0:
			var hit := from + dir * t
			match using:
				DIG:
					at = Vector4(hit.x, hit.y, hit.z, brush)
				LAY:
					hit -= dir * brush * 0.4
					at = Vector4(hit.x, hit.y, hit.z, brush)
				FLATTEN:
					at = Vector4(hit.x, pos.y, hit.z, brush * 1.6)
					flat = 1.0
				SMOOTH:
					at = Vector4(hit.x, hit.y, hit.z, brush * 1.5)
	if at != aimed:
		aimed = at
		material.set_shader_parameter("aim", at)
		material.set_shader_parameter("aim_flat", flat)

var aimed := Vector4.ZERO
const EARTH_BRICKS := 5          # the recipe that presses soil into bricks (`craft::RECIPES`)
var press_next := 0

# ---- a castle ----

## A castle of brick is raised ahead of whoever asks, its gate towards them: a square of curtain wall with a
## walk along the top, a tower at each corner and a keep inside (`terrain::castle`), laid block by block on
## the grid that blocks are laid on by hand, lowest first, a few a frame. A gift: it takes nothing from the
## bag. In a world a server keeps the server is asked, and lays it.
const CASTLE_A_FRAME := 48       # blocks laid a frame
var raising: Array[Vector3] = [] # the middles of the blocks still to lay
var raised := 0                  # how many of them are laid
var castle_key := false          # joined: the next step asks the server for one

func _castle() -> void:
	if online:
		# The server lays it: asked with one step of a key.
		castle_key = true
		dig_note = "A castle is asked for, ahead of you"
		dig_note_for = 4.0
		return
	if not raising.is_empty():
		return
	var look := _look()
	if terrain.kept(pos + Vector3(look.x, 0.0, look.z).normalized() * 18.0, 26.0):
		dig_note = "Too near the trader's ground for a castle"
		dig_note_for = 2.5
		return
	var blocks: PackedVector3Array = terrain.castle_plan(pos, look)
	if blocks.is_empty():
		dig_note = "No ground ahead to build on"
		dig_note_for = 2.5
		return
	raising.assign(Array(blocks))
	raised = 0
	dig_note = "A castle is rising ahead: %d blocks" % raising.size()
	dig_note_for = 4.0

func _raise() -> void:
	if raised >= raising.size():
		if not raising.is_empty():
			raising.clear()
			dig_note = "The castle stands"
			dig_note_for = 3.0
		return
	# Out of a bag filled for it, and the bag put back as it was.
	var had: float = terrain.bag()[10]
	terrain.bag_add(10, 100000.0)
	var touched := {}
	for i in mini(CASTLE_A_FRAME, raising.size() - raised):
		for c: Vector3i in terrain.build(raising[raised], Vector3.ZERO, 1.5, 10, false):
			touched[c] = true
		raised += 1
	terrain.bag_add(10, -1000000.0)
	terrain.bag_add(10, had)
	for c: Vector3i in touched:
		_want(c)

func _tools(delta: float) -> void:
	_block_ghost()
	_aim()
	act_wait -= delta
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED or hands_off or (act_wait > 0.0 and not online):
		return
	var doing := _doing()
	# Laying bricks with none left, soil is pressed into more as it goes: nobody stops to make them.
	if doing == 256 and fill_with == 10 and terrain.bag()[10] < 3.0 and terrain.bag()[1] >= 4.0 and Time.get_ticks_msec() > press_next:
		press_next = Time.get_ticks_msec() + 400
		terrain.make(EARTH_BRICKS)
	# And timber is sawn from wood the same way.
	if doing == 256 and fill_with == 11 and terrain.bag()[11] < 3.0 and terrain.bag()[9] >= 2.0 and Time.get_ticks_msec() > press_next:
		press_next = Time.get_ticks_msec() + 400
		terrain.make(0)
	var fill := doing == 256
	var dig := doing == 128
	var smooth := doing == 512
	var flatten := doing == 1024
	if doing == 0:
		return
	var from := _eye()
	var dir := _look()
	var t: float = terrain.raycast(from, dir, REACH)
	# The trader's ground is kept: nothing is dug, heaped or built there, here or by the server. (Twice the brush
	# is as far as any of them reaches.)
	if t >= 0.0 and terrain.kept(from + dir * t, brush * 2.0):
		dig_note = "The trader's ground: nobody digs or builds here"
		dig_note_for = 1.2
		return
	if online:
		return # the server digs: _keys tells it to
	if dig and trees != null:
		var tree: Dictionary = trees.struck(from, dir, minf(REACH, 3.2))
		if not tree.is_empty() and (t < 0.0 or tree["t"] < t):
			_chop(tree, from + dir * tree["t"])
			return
	if t < 0.0:
		return
	var hit := from + dir * t
	act_wait = 0.12
	var under: int = terrain.material_under(hit + Vector3.UP * 0.3, 2.0)
	if dig:
		# A blow takes as long as what it strikes is hard: earth is quick, rock is work, metal more.
		# Hard ground takes several: each rings and jars, and only the last brings it away.
		var bite := 0.8 if using == LAY else brush
		var need: float = terrain.effort(hit, bite)
		if hit.distance_to(dig_at) > bite:
			dig_at = hit
			dig_done = 0.0
		act_wait = minf(need, 0.5)
		dig_done += act_wait
		body.act(TerrainFigure.DIG)
		if dig_done < need - 0.01:
			_play(dig_sound, -15.0, (1.25 + (under - 2) * 0.06) * randf_range(1.05, 1.2))
			hud.work = dig_done / need
			hud.work_for = 0.6
			return
		dig_done = 0.0
		dig_at = Vector3.INF
		_edited(terrain.dig(hit, bite))
		_cut_at(hit)
		_disturb(hit, bite + 5.0)
		if trees != null:
			# A tree with the ground gone from under it does not stand.
			for tree: Dictionary in trees.rooted(hit, brush):
				_fell(tree, true)
		# Rock rings higher than soil.
		_play(dig_sound, -9.0, 0.8 if under == 3 else (0.95 if under < 2 else 1.25 + (under - 2) * 0.06))
		body.act(TerrainFigure.DIG)
	elif fill:
		# Back from the surface a little, so the new ground stands on the old and not in the player.
		var at := hit - dir * brush * 0.4
		if fill_with >= 10:
			# What is built is laid as a block on the grid, and not where it would close on the builder.
			var b: Dictionary = terrain.block_where(hit, dir, brush, turned)
			var off: Vector3 = pos + Vector3.UP * _height() * 0.5 - b["at"]
			var shut: bool = absf(off.x) < b["half"] + 0.5 and absf(off.z) < b["half"] + 0.5 and absf(off.y) < b["half"] + _height() * 0.5
			if terrain.bag()[fill_with] < 0.5:
				dig_note = "No bricks, and no soil left to press them from: dig some with the pick (E)" if fill_with == 10 else "No %s: press Tab and make some" % MATERIALS[fill_with]
				dig_note_for = 1.5
			elif not shut:
				_edited(terrain.build(hit, dir, brush, fill_with, turned))
				_play(fill_sound, -9.0, 1.3 if fill_with == 10 else 0.75)
				body.act(TerrainFigure.FILL)
				act_wait = 0.3
		elif at.distance_to(pos + Vector3.UP * _height() * 0.5) > brush + 1.0 and terrain.bag()[fill_with] >= 0.5:
			_edited(terrain.fill(at, brush, fill_with))
			_disturb(at, brush + 5.0)
			_play(fill_sound, -10.0, 1.2 if fill_with == 2 else 0.9)
			body.act(TerrainFigure.FILL)
	elif flatten:
		# Level with the player's own feet, so holding it while walking lays a path.
		_edited(terrain.flatten(Vector3(hit.x, pos.y, hit.z), brush * 1.6, fill_with, 0.6))
	else:
		_edited(terrain.smooth(hit, brush * 1.5, 0.8))

# ---- the trader ----

var trader: Node3D
var lantern: OmniLight3D         # at the stall: lit as the light goes
var stall: Node3D
var trading := false             # the panel shows what the trader offers, not what can be made

func _stand_trader() -> void:
	# Somebody to sell ore to, a short walk from where everybody begins: the same place for all, from the land.
	var post: Vector4 = terrain.post()
	if post.w == 0.0:
		return
	trader = Node3D.new()
	var figure := TerrainFigure.new(STAND, Color(0.16, 0.22, 0.18))
	figure.name = "Body"
	trader.add_child(figure)
	var tag := Label3D.new()
	tag.text = "Trader"
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.pixel_size = 0.004
	tag.font_size = 48
	tag.outline_size = 10
	tag.position.y = 2.05
	trader.add_child(tag)
	trader.position = Vector3(post.x, post.y, post.z)
	add_child(trader)
	# A stall to stand at: a counter of boards on trestles, four posts and a cloth over it, a lantern for the
	# dark. It keeps its place and its level; only the trader turns to whoever comes.
	stall = Node3D.new()
	stall.position = trader.position
	var wood := StandardMaterial3D.new()
	wood.albedo_texture = load("res://textures/terrain/timber_colour.jpg")
	wood.normal_enabled = true
	wood.normal_texture = load("res://textures/terrain/timber_normal.jpg")
	wood.albedo_color = Color(0.62, 0.58, 0.54)
	wood.roughness = 0.85
	wood.uv1_triplanar = true
	wood.uv1_scale = Vector3(0.6, 0.6, 0.6)
	var cloth := ShaderMaterial.new()
	cloth.shader = load("res://scripts/terrain_cloth.gdshader")
	cloth.set_shader_parameter("noise_map", noise_map)
	var piece := func(size: Vector3, at: Vector3, look: Material, tilt := 0.0) -> void:
		var box := BoxMesh.new()
		box.size = size
		var m := MeshInstance3D.new()
		m.mesh = box
		m.material_override = look
		m.position = at
		m.rotation.x = tilt
		stall.add_child(m)
	piece.call(Vector3(2.6, 0.08, 0.8), Vector3(0.0, 0.95, -1.0), wood)
	for x: float in [-1.15, 1.15]:
		piece.call(Vector3(0.1, 0.95, 0.7), Vector3(x, 0.47, -1.0), wood)
		for z: float in [-1.45, 0.9]:
			piece.call(Vector3(0.1, 2.5 if z < 0.0 else 2.9, 0.1), Vector3(x * 1.13, 1.25 if z < 0.0 else 1.45, z), wood)
	var awning := PlaneMesh.new()
	awning.size = Vector2(3.0, 2.7)
	awning.subdivide_width = 24
	awning.subdivide_depth = 20
	var over := MeshInstance3D.new()
	over.mesh = awning
	over.material_override = cloth
	over.position = Vector3(0.0, 2.76, -0.28)
	over.rotation.x = -0.17
	over.extra_cull_margin = 0.5
	stall.add_child(over)
	# What is traded, laid out: a few lumps of ore on the counter.
	for k in 5:
		var lump := MeshInstance3D.new()
		var ball := SphereMesh.new()
		ball.radius = 0.09 + 0.02 * (k % 3)
		ball.height = ball.radius * 1.6
		# Lumps as they come out of the ground: rough, many-sided, no two alike, the metal showing dully.
		ball.radial_segments = 6
		ball.rings = 3
		lump.mesh = ball
		var shine := StandardMaterial3D.new()
		shine.albedo_color = [Color(0.05, 0.05, 0.055), Color(0.45, 0.27, 0.13), Color(0.55, 0.55, 0.58), Color(0.72, 0.55, 0.18), Color(0.55, 0.72, 0.82)][k]
		shine.metallic = 0.0 if k == 0 else 0.75
		shine.roughness = 0.8 if k == 0 else 0.5
		shine.normal_enabled = true
		shine.normal_texture = load("res://textures/terrain/timber_normal.jpg")
		shine.uv1_scale = Vector3(2.0, 2.0, 2.0)
		lump.material_override = shine
		lump.scale = Vector3(1.0 + 0.3 * sin(k * 2.1), 0.8 + 0.25 * cos(k * 3.3), 0.9 + 0.3 * sin(k * 5.7 + 1.0))
		lump.rotation = Vector3(k * 1.3, k * 2.9, k * 0.7)
		lump.position = Vector3(-0.9 + k * 0.45, 1.05, -1.0 + 0.1 * (k % 2))
		stall.add_child(lump)
	lantern = OmniLight3D.new()
	lantern.light_color = Color(1.0, 0.72, 0.42)
	lantern.light_energy = 1.6
	lantern.omni_range = 9.0
	lantern.position = Vector3(1.0, 2.2, -0.9)
	stall.add_child(lantern)
	add_child(stall)

func _by_trader() -> bool:
	return trader != null and pos.distance_to(trader.position) <= 6.0

func _trading() -> void:
	if trader == null:
		return
	# They stand on the ground as it now is, turn to whoever comes, and the list goes when they are left.
	var down: float = terrain.raycast(Vector3(trader.position.x, trader.position.y + 6.0, trader.position.z), Vector3.DOWN, 40.0)
	if down >= 0.0:
		trader.position.y = lerpf(trader.position.y, trader.position.y + 6.0 - down, 0.2)
	var to := pos - trader.position
	var near := _by_trader()
	if to.length() < 14.0:
		trader.rotation.y = lerp_angle(trader.rotation.y, atan2(to.x, to.z) + PI, 0.08)
	if trading and not near:
		trading = false
		hud.making_open = false
	if near and not trading and dig_note_for <= 0.0:
		dig_note = "Y: trade"
		dig_note_for = 0.4
	hud.making_title = "The trader" if trading else "Making"
	hud.making_close = "Y closes" if trading else "O: clothes   Tab closes"
	if trading:
		hud.making.clear()
		hud.knows = []
		for t: Dictionary in terrain.trades():
			hud.making.append({"name": (t["name"] as String).capitalize(), "needs": "%s for %s" % [t["takes"], t["gives"]], "what": t["what"], "why": "", "can": t["can"], "known": true})

func _trade(which: int) -> void:
	var all: Array = terrain.trades()
	if which >= all.size():
		return
	var wrong: String = terrain.trade(which, pos)
	dig_note = ("%s: %s for %s" % [(all[which]["name"] as String).capitalize(), all[which]["takes"], all[which]["gives"]]) if wrong == "" else wrong.capitalize()
	dig_note_for = 2.0

func _make(recipe: int) -> void:
	# Makes a thing out of what is carried, if it is known how and there is enough.
	var kit: Dictionary = terrain.kit()
	if recipe >= kit["recipes"].size():
		return
	var r: Dictionary = kit["recipes"][recipe]
	if not r["can"]:
		dig_note = "%s: %s" % [(r["makes"] as String).capitalize(), r["why"]]
		dig_note_for = 2.5
		return
	if terrain.make(recipe) == "":
		dig_note = "Made %s" % ("%d %s" % [r["count"], r["makes"]] if r["count"] > 1 else "a %s" % r["makes"])
		dig_note_for = 2.0
		body.act(TerrainFigure.FILL)

func _knowing() -> void:
	# What has come to be known is said, and the list of what can be made kept as it is.
	var news: PackedStringArray = terrain.learned()
	if not news.is_empty():
		hud.learned_head = "Learned"
		hud.learned = ", ".join(news)
		hud.learned_for = 5.0
	var kit: Dictionary = terrain.kit()
	# What one is the better at for having done it: shown as it is worked at, and said when a level is made.
	var skills: Array = kit["skills"]
	for k in skills.size():
		var sk: Dictionary = skills[k]
		if k < skill_was.size() and (sk["level"] != skill_was[k]["level"] or sk["share"] != skill_was[k]["share"]):
			hud.gained = sk
			hud.gained_for = 4.0
			if sk["level"] > skill_was[k]["level"]:
				hud.learned_head = "Better at it"
				hud.learned = "%s, level %d" % [sk["name"], sk["level"]]
				hud.learned_for = 5.0
	skill_was = skills
	hud.skills = skills
	# A miner feels the seams under their feet: more of them the better a miner they are.
	var felt := PackedStringArray()
	if country:
		for f: Array in terrain.prospect(pos.x, pos.z)["felt"]:
			var below := int(round(f[1] - maxf(terrain.land_height(pos.x, pos.z) - pos.y, 0.0)))
			felt.append("%s %d m" % [f[0], below] if below >= 1 else "%s here" % f[0])
	hud.under = ", ".join(felt)
	_todo(kit)
	var now: PackedInt32Array = kit["made"]
	made_names = kit["things"]
	made_lasts = kit["lasts"]
	# Tools wear with every blow, and the last blow of one is said.
	for k in mini(made.size(), now.size()):
		if made[k] > 0 and now[k] == 0 and made_names[k] != "brick mould": # a mould does not wear; joining a server once said it had
			dig_note = "Your %s has worn out" % made_names[k]
			dig_note_for = 4.0
	made = now
	_trading()
	_dress()
	if wardrobe > 0 and hud.making_open and not trading:
		_wardrobe()
		return
	wardrobe = 0
	if not hud.making_open or trading:
		return
	hud.making.clear()
	for r: Dictionary in kit["recipes"]:
		hud.making.append({"name": ("%d %s" % [r["count"], r["makes"]] if r["count"] > 1 else r["makes"]).capitalize(), "needs": r["needs"], "what": r["what"], "why": r["why"], "can": r["can"], "known": r["known"],
			"picture": "brick" if r["material"] == 10 else ("timber" if r["material"] == 11 else "tool")})
	hud.knows = kit["known"]

## Has on what they would wear, as far as it is theirs: when what they own changes, or what they would wear.
func _dress() -> void:
	var news: PackedStringArray = terrain.earned()
	if not news.is_empty():
		hud.learned_head = "Earned"
		hud.learned = "Yours to wear: " + ", ".join(news)
		hud.learned_for = 6.0
	var owns: int = terrain.owns()
	if owns == owned:
		return
	if me_wants.is_empty():
		me_chose = me_look.size() == 8
		me_wants = TerrainFigure.unpack(me_look) if me_chose else TerrainFigure.anybody(7, true)
		me_under = TerrainFigure.allowed(me_wants, 0)
	owned = owns
	var look := TerrainFigure.pack(TerrainFigure.allowed(me_wants, owns, me_under))
	if look == me_look:
		return
	me_look = look
	var was := body
	body = TerrainFigure.new(STAND, Color(0.42, 0.36, 0.30), me_look, false, TerrainFigure.face_of(TerrainFigure.FACE_KEPT))
	body.transform = was.transform
	body.shadow_only(not third_person)
	add_child(body)
	was.queue_free()
	if held != null:
		_held_arm(held.get_child(0))
	if online:
		terrain.set_face(me_name, me_look)
		terrain.set_pic(TerrainFigure.face_to_send(TerrainFigure.FACE_KEPT))
	# Kept with the name, so they are dressed the same when they come again.
	if me_chose and FileAccess.file_exists(ME_KEPT):
		var kept: Variant = JSON.parse_string(FileAccess.get_file_as_string(ME_KEPT))
		if kept is Dictionary:
			kept["look"] = Array(TerrainFigure.pack(me_wants))
			var f := FileAccess.open(ME_KEPT, FileAccess.WRITE)
			if f != null:
				f.store_string(JSON.stringify(kept))
				f.close()

const ME_KEPT := "user://voxel.me"

## The page of clothes that is up, in the rows things are made in.
func _wardrobe() -> void:
	var all: Array = terrain.wears(pos)
	var pages := ceili(float(all.size()) / WARDROBE_ROWS)
	hud.making_title = "Clothes  %d of %d" % [wardrobe, pages]
	hud.making_close = "O: next   Tab closes"
	hud.making.clear()
	hud.knows = []
	if me_wants.is_empty():
		return
	for k in range((wardrobe - 1) * WARDROBE_ROWS, mini(wardrobe * WARDROBE_ROWS, all.size())):
		var w: Dictionary = all[k]
		var on := _wearing(k)
		var what: String = w["told"]
		if w["has"]:
			what = ("on: press to take it off" if on else "yours: press to put it on") if TerrainFigure.OWNED[k][0] != "dye" else "yours: press to dye the top, the legs, then the hat and cloak"
		hud.making.append({"name": (w["name"] as String).capitalize(), "needs": ("worn" if on else "yours") if w["has"] else w["needs"], "what": what,
			"why": "" if w["has"] or w["how"] == "given" else w["why"], "can": w["has"] or w["can"], "known": true})

func _wearing(k: int) -> bool:
	var o: Array = TerrainFigure.OWNED[k]
	if o[0] == "dye":
		return TerrainFigure.DYED.any(func(what: String) -> bool: return me_wants[what] == o[1])
	return me_wants[o[0]] == o[1]

## A row of the clothes is pressed: what is theirs goes on or comes off; what is not is made or bought, if it can be.
func _wear(k: int) -> void:
	var all: Array = terrain.wears(pos)
	if k >= all.size() or me_wants.is_empty():
		return
	var w: Dictionary = all[k]
	var o: Array = TerrainFigure.OWNED[k]
	var called: String = (w["name"] as String).capitalize()
	dig_note_for = 2.5
	if not w["has"]:
		if not w["can"]:
			dig_note = "%s: %s" % [called, w["why"]]
		elif terrain.have(k, pos) == "":
			dig_note = "%s: yours" % called
			body.act(TerrainFigure.FILL)
		return
	if o[0] == "dye":
		# Onto the next cloth that has not got it, and off them all once they all have.
		var next := TerrainFigure.DYED.filter(func(what: String) -> bool: return me_wants[what] != o[1])
		if next.is_empty():
			for what: String in TerrainFigure.DYED:
				me_wants[what] = me_under[what]
			dig_note = "%s washed out" % called
		else:
			me_wants[next[0]] = o[1]
			dig_note = "%s on the %s" % [called, {"top_dye": "top", "legs_dye": "legs", "trim_dye": "hat and cloak"}[next[0]]]
	elif me_wants[o[0]] == o[1]:
		me_wants[o[0]] = me_under[o[0]]
		dig_note = "%s off" % called
	else:
		me_wants[o[0]] = o[1]
		dig_note = "%s on" % called
	owned = -1 # dressed again at the next look

func _chop(tree: Dictionary, at: Vector3) -> void:
	# Felling: blow after blow at the trunk, and then it goes.
	var need: int = terrain.tree_blows(trees.blows(tree))
	terrain.chopped()
	var done: int = int(chopped.get(tree["id"], 0)) + 1
	chopped[tree["id"]] = done
	act_wait = 0.62
	body.act(TerrainFigure.DIG)
	if not chop_sounds.is_empty():
		_play(chop_sounds[randi() % chop_sounds.size()], -7.0, randf_range(0.92, 1.08))
	if done < need:
		dig_note = "Felling: %d%%" % int(done * 100.0 / need)
		dig_note_for = 1.0
		return
	chopped.erase(tree["id"])
	_fell(tree)

func _fell(tree: Dictionary, roots := false) -> void:
	var wood: float = trees.fell(tree, tree["at"] - pos, roots)
	if wood <= 0.0:
		return
	var bag: PackedFloat32Array = terrain.bag()
	bag[9] += wood
	terrain.bag_set(bag)
	dig_note = "Timber! %d wood" % int(wood)
	dig_note_for = 2.5
	_play(fall_sound, -4.0, clampf(1.0 / sqrt(tree["size"]), 0.8, 1.25))

# ---- the body ----

func _physics_process(delta: float) -> void:
	if terrain == null:
		return
	if online:
		_together()
		return
	var t := Time.get_ticks_usec()
	_boulders(delta)
	_rubble(delta)
	_underground(delta)
	_cave_dust(delta)
	if trees != null and Engine.get_physics_frames() % 300 == 0:
		trees.regrow(clock, pos)
	t = _took("boulders", t)
	_settle()
	t = _took("slumping", t)
	# The body is moved by the extension, with the code the server moves players by (crates/terrain/src/body.rs).
	# It asks the terrain itself and not the mesh, so there is ground to stand on before any of it is drawn.
	var state := {"pos": pos, "vel": vel, "on_ground": on_ground, "crouching": crouching, "swimming": swimming,
		"climbing": climbing, "climb_from": climb_from, "climb_to": climb_to, "climb_t": climb_t}
	_moved(terrain.step_body(state, _keys(), yaw, pitch, _rocks_near(), delta), delta)
	_took("body", t)

func _took(what: String, from: int) -> int:
	# Where the game's own time goes, for tools/soak_terrain.gd: microseconds by part, since it last looked.
	var now := Time.get_ticks_usec()
	spent[what] = int(spent.get(what, 0)) + now - from
	return now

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
	if Input.is_physical_key_pressed(KEY_SHIFT) and stamina > 0.5:
		keys |= 64
	if lamp.visible:
		keys |= 2048
	if turned:
		keys |= 16384
	if castle_key:
		castle_key = false
		keys |= 32768
	if chop_key:
		# One step of the key is one blow at a tree: the server takes the next when its own wait is done.
		chop_key = false
		act_wait = 0.62
		keys |= 128
	if online and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and act_wait <= 0.0:
		keys |= _doing()
	return keys

func _moved(b: Dictionary, delta: float) -> void:
	# Where the body is now, and what that sounds and feels like.
	pos = b["pos"]
	vel = b["vel"]
	on_ground = b["on_ground"]
	crouching = b["crouching"]
	swimming = b["swimming"]
	climbing = b["climbing"]
	scaling = b.get("scaling", false)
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
		if fall_speed > FALL_HARMS:
			harm((fall_speed - FALL_HARMS) * 8.0)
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
	if at < 0 and join_asked == "":
		return
	var server := join_asked if join_asked != "" else (args[at + 1] if at + 1 < args.size() else "127.0.0.1")
	if not ":" in server:
		server += ":7870"
	var k := args.find("--server-key")
	online = true
	net = {"stage": "waiting", "server": server, "key": args[k + 1] if k >= 0 and k + 1 < args.size() else "", "identity": _identity(args)}
	_say_stage()

const IDENTITY_FILE := "user://voxel.identity"

func _identity(args: PackedStringArray) -> String:
	# Who we are to a server: a secret made the first time and kept on this computer, by which it puts us back
	# where we left with what we carried and knew. `--guest` is nobody, `--identity HEX` somebody for this run.
	# `--name NAME --passphrase WORDS` is the same somebody from any computer: the secret is made from the two.
	if "--guest" in args:
		return ""
	var given := args.find("--identity")
	if given >= 0 and given + 1 < args.size():
		return args[given + 1]
	var named := args.find("--name")
	var words := args.find("--passphrase")
	if named >= 0 and words >= 0 and named + 1 < args.size() and words + 1 < args.size():
		return terrain.identity_of(args[named + 1], args[words + 1])
	var kept := FileAccess.get_file_as_string(IDENTITY_FILE).strip_edges()
	if kept.length() == 64 and kept.is_valid_hex_number():
		return kept
	var made: String = terrain.new_identity()
	var f := FileAccess.open(IDENTITY_FILE, FileAccess.WRITE)
	if f == null:
		return made # as somebody for today, if it cannot be written down
	f.store_string(made)
	f.close()
	return made

func _together() -> void:
	# One step of a world the server keeps: it is told what is held down, and says what has come of it.
	if net["stage"] == "waiting":
		# Not until the ground is drawn: the first time, making the shaders can stop the game for a minute, and
		# somebody that long silent is taken to have gone.
		if not queue.is_empty():
			return
		var wrong: String = terrain.join(net["server"], net["key"], net["identity"])
		if wrong == "" and (me_name != "" or me_look.size() > 0):
			terrain.set_face(me_name, me_look)
			terrain.set_pic(TerrainFigure.face_to_send(TerrainFigure.FACE_KEPT))
		if wrong != "":
			net = {"stage": "lost", "why": wrong}
			_say_stage()
	if net["stage"] == "lost":
		if join_asked != "" and Input.is_key_pressed(KEY_ENTER):
			_back_to_start()
		return
	_chop_along()
	# (Taking a block out with a material in hand is a block's work: the server is told the smaller reach.)
	var held_now := _keys()
	net = terrain.net_step(held_now, yaw, pitch, 0.8 if using == LAY and held_now & 128 != 0 else brush, fill_with, _rocks_near() if country else PackedVector4Array())
	if net.has("health"):
		# Health is the server's: it knows of hard landings and of drowning, and puts the fallen where they wake.
		var now := float(net["health"])
		if now < health - 0.5:
			hurt = clampf(hurt + (health - now) / 25.0, 0.25, 1.0)
			unhurt_for = 0.0
		if now <= 0.0 and health > 0.0 and fallen <= 0.0:
			fallen = 0.001
			falls += 1
		health = now
	for line: Array in net.get("said", []):
		_said(line[0], line[1])
	var down: PackedInt64Array = net["down"]
	for k in range(0, down.size(), 2):
		trees.down(down[k], down[k + 1])
	for f: Dictionary in net["fell"]:
		_fell_there(f)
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

func _chop_along() -> void:
	# The server fells the tree, a blow each time the key reaches it: the swing, its sound and how far through
	# are shown here as each is asked for.
	if trees == null or act_wait > 0.0 or hands_off or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED or _doing() != 128:
		return
	var from := _eye()
	var dir := _look()
	var tree: Dictionary = trees.struck(from, dir, minf(REACH, 3.2))
	if tree.is_empty():
		return
	var t: float = terrain.raycast(from, dir, REACH)
	if t >= 0.0 and t <= tree["t"]:
		return
	# The key goes this step, and the blow lands; then the hands are busy until the next.
	var need: int = terrain.tree_blows(trees.blows(tree))
	var done: int = mini(int(chopped.get(tree["id"], 0)) + 1, need)
	chopped[tree["id"]] = done
	chop_key = true
	body.act(TerrainFigure.DIG)
	if not chop_sounds.is_empty():
		_play(chop_sounds[randi() % chop_sounds.size()], -7.0, randf_range(0.92, 1.08))
	dig_note = "Felling: %d%%" % int(done * 100.0 / need)
	dig_note_for = 1.0

func _fell_there(f: Dictionary) -> void:
	# A tree the server says has come down.
	var tree: Dictionary = trees.at_foot(f["at"])
	if tree.is_empty():
		return # further off than the trees we hold: it is not drawn standing when we come to it (`down`)
	chopped.erase(tree["id"])
	var wood: float = trees.fell(tree, f["away"], f["roots"])
	var far: float = (f["at"] as Vector3).distance_to(pos)
	if far < 4.5 and wood > 0.0:
		dig_note = "Timber! %d wood" % int(wood)
		dig_note_for = 2.5
	if far < 90.0:
		_play(fall_sound, -4.0 - far * 0.25, clampf(1.0 / sqrt(tree["size"]), 0.8, 1.25))

func _back_to_start() -> void:
	# From a server that could not be reached, or was lost: the start screen again, to give another.
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_tree().change_scene_to_file.call_deferred("res://voxel_start.tscn")

func _say_stage() -> void:
	match net["stage"]:
		"waiting":
			notice.text = "Drawing the ground..."
		"joining":
			notice.text = "Joining..."
		"loading":
			notice.text = "Fetching what has been dug: %d%%" % int(net["loaded"] * 100.0)
		"lost":
			if join_asked != "":
				notice.text = "Not connected: %s.\nPress Enter to go back and try again." % net["why"]
			else:
				notice.text = "Not connected: %s.\nStart again to rejoin." % net["why"]
		_:
			notice.text = ""

func _hear_op(op: Dictionary) -> void:
	var far: float = op["at"].distance_to(_eye())
	if int(op["what"]) == 0 and far < 60.0:
		_cut_at(op["at"]) # somebody else's digging leaves bare rock too
	if far > 40.0:
		return
	var quiet := -far * 0.6
	# Whoever stands within reach of it is taken to have done it, and swings.
	for id in people:
		var who: Node3D = people[id]
		if who.position.distance_to(op["at"]) < REACH + float(op["radius"]) + 1.0 and int(op["what"]) <= 1:
			(who.get_node("Body") as TerrainFigure).act(TerrainFigure.DIG if int(op["what"]) == 0 else TerrainFigure.FILL)
			break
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
		# Who they are comes apart from where they are, a moment later, and they may change it.
		# They have on only what is theirs, whatever they say (the server says what that is).
		if o.has("look") and (o["look"] as PackedByteArray).size() == 8:
			o["look"] = TerrainFigure.pack(TerrainFigure.allowed(TerrainFigure.unpack(o["look"]), o.get("owns", 0)))
		# Their own face comes a piece at a time: they are stood again when all of it is here.
		var pic: int = o.get("pic", 0)
		if o.has("look") and (not who.has_meta("look") or who.get_meta("look") != o["look"] or who.get_meta("pic", 0) != pic):
			who.set_meta("look", o["look"])
			who.set_meta("pic", pic)
			var was := who.get_node("Body")
			who.remove_child(was)
			was.queue_free()
			var theirs: Texture2D = TerrainFigure.face_sent(terrain.pic_of(id)) if pic != 0 else null
			var as_chosen := TerrainFigure.new(STAND, Color.from_hsv(fmod(id * 0.381 + 0.65, 1.0), 0.42, 0.34), o["look"], false, theirs)
			as_chosen.name = "Body"
			who.add_child(as_chosen)
		if o.get("name", "") != "":
			(who.get_node("Name") as Label3D).text = o["name"]
		var tall := CROUCH if o["crouching"] else STAND
		# Nothing says how they move but where they are from one telling to the next: how fast over the ground,
		# and whether there is ground or water under them.
		var at: Vector3 = o["pos"]
		var step := get_process_delta_time()
		var gone: Vector3 = at - who.position
		var speed := lerpf(float(who.get_meta("speed", 0.0)), Vector2(gone.x, gone.z).length() / maxf(step, 0.001), 0.2)
		who.set_meta("speed", speed)
		var wet := water_over(at + Vector3.UP * 1.0) > 0.0
		var under: float = terrain.raycast(at + Vector3.UP * 0.5, Vector3.DOWN, 1.3)
		var figure := who.get_node("Body") as TerrainFigure
		# (Begun when they are told to be at it, not for as long as they are: one done once is done once.)
		var told := int(o.get("emote", 0))
		if told != int(who.get_meta("emote", 0)):
			who.set_meta("emote", told)
			figure.emote(told)
		var facing: float = o["yaw"]
		var went := gone / maxf(step, 0.001)
		# (Going up a face: rising steadily, hardly moving over the ground, with the face before them.)
		var rising := lerpf(float(who.get_meta("rising", 0.0)), gone.y / maxf(step, 0.001), 0.2)
		who.set_meta("rising", rising)
		var up_a_face: bool = under < 0.0 and not wet and rising > 0.7 and rising < 2.0 and speed < 1.2 \
			and terrain.raycast(at + Vector3.UP * 1.1, Vector3(-sin(float(o["yaw"])), 0.0, -cos(float(o["yaw"]))), 1.0) >= 0.0
		figure.pose(step, speed, o["crouching"], wet, under < 0.0 and not wet and not up_a_face, up_a_face,
			-went.x * sin(facing) - went.z * cos(facing), went.x * cos(facing) - went.z * sin(facing))
		who.position = at
		who.rotation.y = o["yaw"]
		who.get_node("Name").position.y = tall + 0.3
		who.get_node("Lamp").position.y = tall - 0.25
		who.get_node("Lamp").rotation.x = o["pitch"]
		who.get_node("Lamp").visible = o["lamp"]
	for id in people.keys():
		if not here.has(id):
			people[id].queue_free()
			people.erase(id)

func _make_person(id: int) -> Node3D:
	# The mannequin in a coat of their own colour, with a name over it and a lamp.
	var who := Node3D.new()
	var figure := TerrainFigure.new(STAND, Color.from_hsv(fmod(id * 0.381 + 0.65, 1.0), 0.42, 0.34))
	figure.name = "Body"
	who.add_child(figure)
	var tag := Label3D.new()
	tag.name = "Name"
	tag.text = "Player %d" % id
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.pixel_size = 0.004
	tag.font_size = 48
	tag.outline_size = 10
	who.add_child(tag)
	# What they last said, over their name for a while.
	var says := Label3D.new()
	says.name = "Says"
	says.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	says.pixel_size = 0.004
	says.font_size = 40
	says.outline_size = 10
	says.modulate = Color(1.0, 0.93, 0.72)
	says.width = 700.0
	says.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	says.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	says.visible = false
	who.add_child(says)
	var light := lamp.duplicate() as OmniLight3D
	for extra in light.get_children():
		extra.free() # one light each is enough for somebody else's
	light.name = "Lamp"
	light.shadow_enabled = false # one lamp that throws shadows is dear enough
	light.position.z = -0.4
	who.add_child(light)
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

# Under ground. Rock that was lately cut is bare, and lichen comes back over it in `LICHEN_SECS` (the ground's
# shader is told where, `fresh`); and water finds its way through a roof and drips, from the same few places
# near whoever is under it, each in its own time, with a splash where it lands.
const LICHEN_SECS := 240.0
const DRIPS := 7
var cuts: Array = []          # [where, when] of the latest places rock was cut
var cuts_told := 0.0
var drips: Array = []
var drip_mesh: SphereMesh
var drip_find := 0.0

# Dust on the air under ground, seen in the lamp: fine dust everywhere, slow and many; flecks, fewer, larger and
# sinking; and a puff off the face where the pick strikes. Its colour is the ground's it is in.
var cave_dust: Array = []      # the two that hang in the air
var dust_look: ShaderMaterial
var dust_puffs: Array = []
var dust_puff := 0
var dust_tint := Vector3(1.0, 0.86, 0.68)

func _make_cave_dust() -> void:
	dust_look = ShaderMaterial.new()
	dust_look.shader = load("res://scripts/terrain_cave_dust.gdshader")
	var fade := Curve.new()
	fade.add_point(Vector2(0.0, 0.0))
	fade.add_point(Vector2(0.2, 1.0))
	fade.add_point(Vector2(0.8, 1.0))
	fade.add_point(Vector2(1.0, 0.0))
	var fading := CurveTexture.new()
	fading.curve = fade
	# [how many, how long each lasts, least and most size, how fast it sinks, how much the air stirs it]
	for kind: Array in [[900, 14.0, 0.009, 0.022, -0.004, 0.10], [110, 9.0, 0.025, 0.05, -0.05, 0.04]]:
		var dust := GPUParticles3D.new()
		dust.amount = kind[0]
		dust.lifetime = kind[1]
		dust.preprocess = kind[1]
		dust.randomness = 1.0
		dust.visibility_aabb = AABB(Vector3.ONE * -12.0, Vector3.ONE * 24.0)
		dust.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var how := ParticleProcessMaterial.new()
		how.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		how.emission_box_extents = Vector3(7.0, 3.0, 7.0)
		how.direction = Vector3(0.3, 0.1, 0.2)
		how.spread = 180.0
		how.initial_velocity_min = 0.005
		how.initial_velocity_max = 0.05
		how.gravity = Vector3(0.0, kind[4], 0.0)
		how.scale_min = kind[2]
		how.scale_max = kind[3]
		how.turbulence_enabled = true
		how.turbulence_noise_strength = 0.25
		how.turbulence_noise_scale = 2.0
		how.turbulence_influence_min = kind[5] * 0.3
		how.turbulence_influence_max = kind[5]
		how.alpha_curve = fading
		dust.process_material = how
		dust.draw_pass_1 = QuadMesh.new()
		dust.material_override = dust_look
		dust.visible = false
		add_child(dust)
		cave_dust.append(dust)
	for k in 4:
		var puff := CPUParticles3D.new()
		puff.mesh = QuadMesh.new()
		puff.material_override = dust_look
		puff.emitting = false
		puff.one_shot = true
		puff.amount = 40
		puff.lifetime = 2.6
		puff.explosiveness = 0.95
		puff.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		puff.emission_sphere_radius = 0.35
		puff.spread = 180.0
		puff.initial_velocity_min = 0.1
		puff.initial_velocity_max = 0.9
		puff.damping_min = 1.2
		puff.damping_max = 2.0
		puff.gravity = Vector3(0.0, -0.12, 0.0)
		puff.scale_amount_min = 0.01
		puff.scale_amount_max = 0.035
		var thin := Gradient.new()
		thin.set_color(0, Color(1, 1, 1, 1))
		thin.set_color(1, Color(1, 1, 1, 0))
		puff.color_ramp = thin
		puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(puff)
		dust_puffs.append(puff)

func _cave_dust(delta: float) -> void:
	var under := inside > 0.4 and not underwater
	if not under and cave_dust.is_empty():
		return
	if cave_dust.is_empty():
		_make_cave_dust()
	for dust: GPUParticles3D in cave_dust:
		dust.visible = under
		dust.position = camera.position
	# Earth's dust is brown and a rock's pale; it is the lamp's colour that shows it.
	var ground: int = terrain.material_under(pos + Vector3.UP * 0.3, 2.0)
	var want := Vector3(0.95, 0.74, 0.5) if ground == 1 or ground == 0 else (Vector3(1.0, 0.9, 0.7) if ground == 3 else Vector3(0.92, 0.9, 0.86))
	dust_tint = dust_tint.lerp(want, 1.0 - exp(-delta * 0.8))
	dust_look.set_shader_parameter("tint", dust_tint * Vector3(lamp.light_color.r, lamp.light_color.g, lamp.light_color.b))
	dust_look.set_shader_parameter("lamp_at", lamp.global_position)
	dust_look.set_shader_parameter("strength", (3.6 if lamp.visible else 0.0) * smoothstep(0.4, 0.8, inside))

func _cut_at(at: Vector3) -> void:
	_water_stirred(at)
	if inside > 0.4 and not dust_puffs.is_empty():
		# A blow under ground: dust off the face, hanging a moment in the lamp.
		var puff: CPUParticles3D = dust_puffs[dust_puff % dust_puffs.size()]
		dust_puff += 1
		puff.position = at
		puff.restart()
	var now := Time.get_ticks_msec() / 1000.0
	for c: Array in cuts:
		if (c[0] as Vector3).distance_to(at) < 2.0:
			c[1] = now
			cuts_told = 0.0
			return
	cuts.append([at, now])
	if cuts.size() > 8:
		cuts.pop_front()
	cuts_told = 0.0

func _underground(delta: float) -> void:
	cuts_told -= delta
	if cuts_told <= 0.0:
		cuts_told = 1.0
		var now := Time.get_ticks_msec() / 1000.0
		var told := PackedVector4Array()
		for k in 8:
			if k < cuts.size():
				var at: Vector3 = cuts[k][0]
				told.append(Vector4(at.x, at.y, at.z, clampf((now - float(cuts[k][1])) / LICHEN_SECS, 0.0, 1.0)))
			else:
				told.append(Vector4(0.0, -100000.0, 0.0, 1.0))
		material.set_shader_parameter("fresh", told)
	# Drips: places in the roof near them, found a few at a time and kept while they are near.
	var under := inside > 0.5 and not underwater
	drip_find -= delta
	if under and drips.size() < DRIPS and drip_find <= 0.0:
		drip_find = 0.3
		var a := randf() * TAU
		var from := pos + Vector3(cos(a), 0.0, sin(a)) * randf_range(1.5, 9.0) + Vector3.UP * 1.2
		if terrain.distance(from) > 0.4:
			var up: float = terrain.raycast(from, Vector3.UP, 12.0)
			var down: float = terrain.raycast(from, Vector3.DOWN, 12.0)
			if up >= 0.0 and down >= 0.0:
				if drip_mesh == null:
					drip_mesh = SphereMesh.new()
					drip_mesh.radius = 0.018
					drip_mesh.height = 0.07
					drip_mesh.radial_segments = 6
					drip_mesh.rings = 3
					var water_look := StandardMaterial3D.new()
					water_look.albedo_color = Color(0.75, 0.85, 0.9)
					water_look.roughness = 0.05
					water_look.metallic = 0.3
					water_look.emission_enabled = true
					water_look.emission = Color(0.25, 0.3, 0.32) # or it is not seen by a lamp at all
					drip_mesh.material = water_look
				var drop := MeshInstance3D.new()
				drop.mesh = drip_mesh
				drop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				drop.visible = false
				add_child(drop)
				var spray := CPUParticles3D.new()
				spray.mesh = drip_mesh
				spray.emitting = false
				spray.one_shot = true
				spray.amount = 5
				spray.lifetime = 0.35
				spray.explosiveness = 1.0
				spray.direction = Vector3.UP
				spray.spread = 50.0
				spray.initial_velocity_min = 0.6
				spray.initial_velocity_max = 1.3
				spray.gravity = Vector3(0.0, -9.8, 0.0)
				spray.scale_amount_min = 0.4
				spray.scale_amount_max = 0.7
				spray.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				spray.position = from + Vector3.DOWN * (down - 0.03)
				add_child(spray)
				drips.append({"drop": drop, "spray": spray, "top": from + Vector3.UP * (up - 0.04), "floor": from.y - down,
					"every": randf_range(1.4, 6.0), "wait": randf() * 3.0, "fall": -1.0})
	var i := 0
	while i < drips.size():
		var d: Dictionary = drips[i]
		var drop: MeshInstance3D = d["drop"]
		var top: Vector3 = d["top"]
		i += 1
		# Left behind, or the roof it hung from is gone: no more of it.
		if top.distance_to(pos) > 16.0 or (not under and d["fall"] < 0.0) or (d["fall"] < 0.0 and terrain.distance(top + Vector3.UP * 0.3) > 0.1):
			drop.queue_free()
			(d["spray"] as Node).queue_free()
			i -= 1
			drips.remove_at(i)
			continue
		if d["fall"] < 0.0:
			# Gathering on the rock: seen swelling for the last of its wait.
			d["wait"] -= delta
			drop.visible = d["wait"] < 0.5
			drop.position = top
			drop.scale = Vector3.ONE * clampf(1.0 - d["wait"] * 2.0, 0.2, 1.0)
			if d["wait"] <= 0.0:
				d["fall"] = 0.0
		else:
			d["fall"] += delta
			var y: float = top.y - 0.5 * GRAVITY * d["fall"] * d["fall"]
			var wet_at := top
			wet_at.y = d["floor"]
			var level: float = maxf(d["floor"], d["floor"] + water_over(wet_at))
			if y <= level:
				drop.visible = false
				d["fall"] = -1.0
				d["wait"] = d["every"] * randf_range(0.8, 1.25)
				var spray: CPUParticles3D = d["spray"]
				spray.position.y = level + 0.03
				spray.restart()
				var far := top.distance_to(pos)
				if not wet_steps.is_empty() and far < 14.0:
					# (A footfall in water, far higher and smaller: the same sound at a drop's size.)
					_play(wet_steps[randi() % wet_steps.size()], -16.0 - far * 1.6, randf_range(2.4, 3.2))
			else:
				drop.position = Vector3(top.x, y, top.z)
				drop.scale = Vector3(1.0, 1.0 + d["fall"] * 2.0, 1.0)

# What was built and has lost its footing comes down as blocks: tumbling, knocking on what they land on, lying
# a moment and going into the earth that `World::fall` leaves there. Only to be seen: the ground itself has
# already changed, alike for everybody. They ask the terrain where it is, as boulders do.
var rubble: Array = []
var rubble_mesh: BoxMesh
var rubble_look: Array = [null, null]

func _rubble(delta: float) -> void:
	var fresh: Array = terrain.take_fell()
	if not fresh.is_empty():
		if rubble_mesh == null:
			rubble_mesh = BoxMesh.new()
			rubble_mesh.size = Vector3(0.9, 0.45, 0.45)
			for k in 2:
				var look := StandardMaterial3D.new()
				look.albedo_color = Color(0.85, 0.84, 0.82) if k == 0 else Color(0.9, 0.9, 0.9)
				look.roughness = 0.95
				var named: String = ["brick", "timber"][k]
				look.albedo_texture = load("res://textures/terrain/%s_colour.jpg" % named)
				look.normal_enabled = true
				look.normal_texture = load("res://textures/terrain/%s_normal.jpg" % named)
				look.uv1_triplanar = true
				look.uv1_scale = Vector3(0.6, 0.6, 0.6)
				rubble_look[k] = look
		var loud := 0
		for f: Array in fresh:
			var at: Vector3 = f[0]
			if at.distance_squared_to(pos) > 90.0 * 90.0 or rubble.size() >= 160:
				continue
			var piece := MeshInstance3D.new()
			piece.mesh = rubble_mesh
			piece.material_override = rubble_look[1 if int(f[1]) == 11 else 0]
			piece.position = at
			piece.rotation = Vector3(randf() * TAU, randf() * TAU, randf() * TAU)
			add_child(piece)
			rubble.append({"node": piece, "vel": Vector3(randf_range(-1.2, 1.2), randf_range(-0.5, 1.0), randf_range(-1.2, 1.2)),
				"spin": Vector3(randf_range(-5.0, 5.0), randf_range(-5.0, 5.0), randf_range(-5.0, 5.0)), "wait": randf() * 0.25, "lain": 0.0})
			loud += 1
		if loud > 0:
			_play(dig_sound, clampf(-14.0 + loud * 0.25, -14.0, -3.0), randf_range(0.45, 0.55))
			if loud > 8 and (fresh[0][0] as Vector3).distance_to(pos) < 14.0:
				dip_vel = minf(dip_vel, -0.5) # felt through the feet
	var i := 0
	while i < rubble.size():
		var b: Dictionary = rubble[i]
		var piece: MeshInstance3D = b["node"]
		i += 1
		if b["wait"] > 0.0:
			b["wait"] -= delta # not all at the one instant
			continue
		var v: Vector3 = b["vel"]
		var p := piece.position
		if b["lain"] <= 0.0:
			v.y -= GRAVITY * delta
			p += v * delta
			var d: float = terrain.distance(p)
			if d < 0.3:
				var out: Vector3 = terrain.normal(p)
				p += out * (0.3 - d)
				var into := v.dot(out)
				if into < 0.0:
					if into < -4.0 and randf() < 0.3:
						_play(dig_sound, clampf(-24.0 - into, -24.0, -10.0), randf_range(0.6, 0.8))
					v -= out * into * 1.25
					v *= 0.6
					b["spin"] *= 0.5
				if v.length() < 0.8 and out.y > 0.5:
					b["lain"] = 0.001
			piece.position = p
			piece.rotation += b["spin"] * delta
			b["vel"] = v
			if p.y < pos.y - 60.0:
				b["lain"] = 9.0
		else:
			# Lying: a breath, and then down into the earth it has become.
			b["lain"] += delta
			if b["lain"] > 1.2:
				piece.position.y -= delta * 0.35
		if b["lain"] > 2.8:
			piece.queue_free()
			i -= 1
			rubble.remove_at(i)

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
	var t := Time.get_ticks_usec()
	frame_began = t
	frame_no += 1
	_camera()
	_under_water()
	_tools(delta)
	_raise()
	t = _took("camera and tools", t)
	_stream(delta)
	if trees != null:
		trees.tick(delta)
	_far(delta)
	# One heavy thing a frame. A chunk's surface is 3 ms of this thread's time, and a frame has 16 in all with
	# most already owed to the drawing: three chunks meshed, grass begun, plants begun and plants landing all
	# in one frame was a frame of 30 ms, and felt. So: a chunk a frame while only the edge of the world is
	# coming in, every third frame left for what grows, and the whole budget only when there is a pile of
	# ground to make (a new place, a long fall), when the frames are late whatever is done.
	if queue.size() > MESH_RUSH:
		_mesh_some(MESH_MS)
	elif not batch.is_empty() or not batch_made.is_empty():
		_mesh_some(SLIDE_MS) # a slide is held up until it is drawn: two chunks of it a frame, not one
	elif frame_no % 3 != 0:
		_mesh_some(0.01)
	t = _took("meshing", t)
	_warmed()
	_tend_jobs()
	t = _took("finished jobs", t)
	_tend_grass(delta)
	t = _took("grass", t)
	_tend_plants(delta)
	_tend_canopy(delta)
	_tend_shore(delta)
	_tend_stones(delta)
	t = _took("plants", t)
	_water_finds_its_level(delta)
	_tread(delta)
	_lens(delta)
	_glass(delta)
	_weather(delta)
	_light_air()
	life.tend(delta, self)
	_govern(delta)
	t = _took("light", t)
	_listen(delta)
	t = _took("listening", t)
	_wellbeing(delta)
	_help_line()
	_took("words", t)

## Hurt by so much. Alone, health is the player's own affair; in a world a server keeps it is the server's
## (`voxel_net::server` `fare`), which says how we are with every step.
func harm(much: float) -> void:
	if fallen > 0.0 or much <= 0.0 or online:
		return
	health = maxf(health - much, 0.0)
	hurt = clampf(hurt + much / 25.0, 0.25, 1.0)
	unhurt_for = 0.0
	if health <= 0.0:
		fallen = 0.001
		falls += 1

func _wellbeing(delta: float) -> void:
	# What the world does to the body, and the body's getting over it.
	hurt = maxf(hurt - delta * 1.2, 0.0)
	unhurt_for += delta
	if fallen > 0.0:
		# The picture goes dark, and they wake where they started.
		fallen += delta
		if fallen > 1.6 and health <= 0.0 and not online:
			pos = start_pos
			vel = Vector3.ZERO
			health = 100.0
			stamina = 100.0
			breath = 100.0
		if fallen > 3.2:
			fallen = 0.0
	else:
		var running := Input.is_physical_key_pressed(KEY_SHIFT) and on_ground and Vector2(vel.x, vel.z).length() > WALK * 1.5
		stamina = clampf(stamina + delta * (-9.0 if running else (14.0 if on_ground else 5.0)), 0.0, 100.0)
		# A breath lasts so long with the head under, then the water does harm.
		breath = clampf(breath + delta * 100.0 * (-1.0 / BREATH_SECS if underwater else 0.5), 0.0, 100.0)
		if breath <= 0.0:
			harm(14.0 * delta)
		# Fallout does harm out in it and little under a roof: a reason to have dug somewhere to go.
		var dose := float(sky_now["fallout"]) * (1.0 - shut)
		if dose > 0.25:
			harm(dose * 2.2 * delta)
		if unhurt_for > 6.0 and not online:
			health = minf(health + delta * 2.5, 100.0)
		hud.warning = "Fallout: get under a roof" if dose > 0.25 else ("Out of breath" if breath < 25.0 and underwater else "")
		dig_note_for -= delta
		if dig_note_for <= 0.0:
			emote_page = 0 # the list has gone: numbers are materials again
		if hud.warning == "" and dig_note_for > 0.0:
			hud.warning = dig_note
		if hud.warning == "" and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and not always_active and not (chart != null and chart.visible):
			hud.warning = "Click to look around.   1 to 8 take up a tool or something to build with (B puts it away).   Tab: make things.   Esc lets the mouse go, F1 shows every key."
	hud.health = health
	hud.wind = stamina
	hud.breath = breath
	hud.hurt = hurt
	hud.dark = smoothstep(0.0, 1.2, fallen) * (1.0 - smoothstep(2.2, 3.2, fallen)) if fallen > 0.0 else 0.0
	hud.bearing = rad_to_deg(-yaw)
	hud.hour = "%02d:%02d" % [int(day * 24.0) % 24, int(day * 1440.0) % 60]
	hud.sky = "%s, %s" % [weather_words(), moon_words()]
	var top: float = terrain.raycast(Vector3(pos.x, UP_CHUNKS * terrain.chunk_size() - 0.5, pos.z), Vector3.DOWN, 80.0)
	var under: float = UP_CHUNKS * terrain.chunk_size() - 0.5 - top - pos.y if top >= 0.0 else 0.0
	hud.where = "%d east, %d south, %s" % [roundi(pos.x), roundi(pos.z), "%d under ground" % roundi(under) if under > 2.5 else "%d up" % roundi(pos.y)]
	# What is carried: whatever there is any of, and what is in hand to build with.
	var carried: PackedFloat32Array = terrain.bag()
	var worth := 0.0
	hud.building = building
	if not building:
		hud.hint = ""
	elif using == LAY:
		hud.hint = "%s: click lays a block where the outline is, right click takes one out.   / turns blocks" % SLOTS[slot][0]
	elif using == DIG:
		hud.hint = "Pick: click digs, and fells trees."
	else:
		hud.hint = "%s: click inside the ring.   [ ] changes its size" % SLOTS[slot][0]
	# Up against a face and getting nowhere: how it is gone up is said.
	if on_ground and not scaling and not climbing and _keys() & 1 != 0 and Vector2(vel.x, vel.z).length() < 0.4 \
			and terrain.raycast(pos + Vector3.UP * 1.1, Vector3(-sin(yaw), 0.0, -cos(yaw)), 0.9) >= 0.0 and dig_note_for <= 0.0 \
			and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT): # (not to somebody tunnelling)
		dig_note = "Hold Space to climb"
		dig_note_for = 1.5
	hud.slot = slot
	hud.slots.clear()
	for k in SLOTS.size():
		var m: int = SLOTS[k][2]
		var have := -1
		if m >= 0:
			# (Bricks and timber: with what could be made of the soil and wood carried.)
			have = int(carried[m]) + (int(carried[1] / 4.0) * 8 if m == 10 else (int(carried[9] / 2.0) * 6 if m == 11 else 0))
		hud.slots.append([SLOTS[k][0], have, SLOTS[k][3], SLOTS[k][1]])
	# What a click would strike: said by the crosshair.
	hud.aimed_at = ""
	if building and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var off: float = terrain.raycast(_eye(), _look(), REACH)
		if off >= 0.0:
			var struck: int = terrain.material_under(_eye() + _look() * (off + 0.15), 1.0)
			if struck >= 0 and struck < MATERIALS.size():
				hud.aimed_at = MATERIALS[struck]
	hud.alone = not online
	hud.using = using
	hud.reach = brush
	hud.bag.clear()
	for k in carried.size():
		worth += carried[k] * WORTH[k]
		if carried[k] >= 0.5 and not (building and k in [1, 2, 3, 10, 11]):
			hud.bag.append({"name": MATERIALS[k], "count": int(carried[k]), "colour": BAG_COLOURS[k], "picture": MATERIALS[k] if k in [0, 1, 2, 3, 10, 11] else ""})
	for k in made.size():
		if made[k] > 0 and made_names[k] != "brick mould": # everybody has one, always
			hud.bag.append({"name": made_names[k], "count": 1, "colour": MADE_COLOURS[k % MADE_COLOURS.size()], "picture": "tool", "left": minf(float(made[k]) / made_lasts[k], 1.0)})
	hud.worth = int(worth)
	know_wait -= delta
	if know_wait <= 0.0:
		know_wait = 0.25
		_knowing()
	hud.marks.clear()
	hud.here.clear()
	if online:
		hud.here.append(me_name if me_name != "" else "You")
	for id in people:
		var to: Vector3 = people[id].position - pos
		hud.marks.append({"bearing": rad_to_deg(atan2(to.x, -to.z)), "colour": Color(0.55, 0.85, 1.0)})
		hud.here.append("%s   %d m" % [(people[id].get_node("Name") as Label3D).text, int(to.length())])
		# What they said stays over them a while, just over their name.
		var left := float(people[id].get_meta("said_for", 0.0)) - delta
		people[id].set_meta("said_for", left)
		var over := people[id].get_node("Says") as Label3D
		over.position = (people[id].get_node("Name") as Label3D).position + Vector3.UP * 0.22
		if left <= 0.0:
			over.visible = false
	if trader != null:
		# The trader is on the compass in gold, wherever in the country one is.
		var to: Vector3 = trader.position - pos
		hud.marks.append({"bearing": rad_to_deg(atan2(to.x, -to.z)), "colour": Color(0.95, 0.78, 0.35)})
	if chart != null and chart.mark != Vector2.INF:
		# A mark set on the map is on the compass too, with how far off it is.
		var to := chart.mark - Vector2(pos.x, pos.z)
		hud.marks.append({"bearing": rad_to_deg(atan2(to.x, -to.y)), "colour": TerrainMap.MARK.lightened(0.35), "said": TerrainMap.far_said(to.length())})
	_charts()

func weather_words() -> String:
	var raining: float = sky_now["rain"]
	var cloud: float = sky_now["cloud"]
	if sky_now["fallout"] > 0.3:
		return "fallout"
	var said := "storm" if storming and raining > 0.5 else ("heavy rain" if raining > 0.6 else ("rain" if raining > 0.2 else ("drizzle" if raining > 0.02 else ("overcast" if cloud > 0.75 else ("cloudy" if cloud > 0.35 else "fair")))))
	if raining > 0.02 and cold > 0.75:
		said = "blizzard" if (storming or sky_now["wind"] > 0.75) and raining > 0.5 else ("heavy snow" if raining > 0.6 else ("snow" if raining > 0.2 else "a few flakes"))
	elif raining > 0.02 and cold > 0.25:
		said = "sleet"
	if sky_now["mist"] > 0.8 and raining < 0.02:
		said = "fog"
	elif sky_now["mist"] > 0.45 and raining < 0.02:
		said += ", misty"
	if sky_now["wind"] > 0.9:
		said += ", a gale"
	elif sky_now["wind"] > 0.65:
		said += ", windy"
	if sky_now["ether"] > 0.3:
		said = "ethereal, " + said
	return said

func moon_words() -> String:
	return ["new moon", "waxing crescent", "first quarter", "waxing gibbous", "full moon", "waning gibbous", "last quarter", "waning crescent"][int(fposmod(moon * 8.0 + 0.5, 8.0))]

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
	body.drawn_on = 2 # (every frame: the body is made again when its look changes)
	body.shadow_only(not third_person)
	body.position = pos
	body.rotation.y = yaw
	body.pose(get_process_delta_time(), Vector2(vel.x, vel.z).length(), crouching, swimming, not on_ground and not swimming and not climbing and not scaling, climbing or scaling,
		-vel.x * sin(yaw) - vel.z * cos(yaw), vel.x * cos(yaw) - vel.z * sin(yaw))
	terrain.set_emote(body.emoting)
	lamp.position = eye + look * 0.3 + Vector3.UP * 0.1
	_held(get_process_delta_time())

# The pick as its owner sees it: in the hand at the edge of the view, swung when they dig. Through their own eyes
# there was nothing of them in the picture at all.
var held: Node3D
var held_tilt := HELD_REST
var held_sway := 0.0
const HELD_REST := -64.0
const HELD_NEAR := 0.3

func _held(delta: float) -> void:
	if held == null:
		held = Node3D.new()
		var tool := TerrainFigure._make_pick()
		tool.rotation_degrees.y = 90.0 # its head fore and aft, as it is swung
		tool.position.y = -0.24        # held a third of the way up, where the hand shows in the picture
		for part: Node in tool.find_children("*", "MeshInstance3D", true, false):
			(part as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			(part as MeshInstance3D).extra_cull_margin = 4.0
		held.add_child(tool)
		camera.add_child(held)
		_held_arm(tool)
	held.visible = building and not third_person and not swimming and not underwater
	if not held.visible:
		return
	# The swing: back over the shoulder, down hard, and up again, in time with the body's own.
	var want := HELD_REST
	if body.pick.visible and body.clock < body.busy_until:
		var whole: float = body.player.get_animation(TerrainFigure.DIG).length / float(TerrainFigure.HASTE[TerrainFigure.DIG]) * 0.85
		var t := clampf(1.0 - (body.busy_until - body.clock) / whole, 0.0, 1.0)
		if t < 0.38:
			want = lerpf(HELD_REST, 12.0, smoothstep(0.0, 0.38, t))
		elif t < 0.52:
			want = lerpf(12.0, -112.0, (t - 0.38) / 0.14)
		else:
			want = lerpf(-112.0, HELD_REST, smoothstep(0.52, 1.0, t))
		held_tilt = want
	else:
		held_tilt = lerpf(held_tilt, want, 1.0 - exp(-delta * 10.0))
	# It goes with the step, a little.
	held_sway += delta * Vector2(vel.x, vel.z).length() * 1.6
	var step := Vector3(sin(held_sway) * 0.012, absf(cos(held_sway)) * 0.012, 0.0) if on_ground else Vector3.ZERO
	# Drawn a third the size at a third the distance: the same in the picture, and nearer the eye than any
	# wall can come, so it never passes into one.
	held.scale = Vector3.ONE * HELD_NEAR
	held.position = (Vector3(0.44, -0.27, -0.38) + step) * HELD_NEAR
	held.rotation_degrees = Vector3(held_tilt, 0.0, -7.0)

var arm_turn := -1.0 # degrees round the handle the arm comes from; under 0, whichever lies best (tools try others)
var arm_up := 0.38   # how far up the handle from the butt the hand is
var arm_clip_at := 0.0

## The hand on the pick and the forearm behind it: the player's own body, as others see it, stood so that the
## hand it holds a pick in is on this one, and only that forearm and hand of it drawn (`terrain_arm.gdshader`).
func _held_arm(tool: Node3D) -> void:
	var was := held.get_node_or_null("Arm")
	if was != null:
		held.remove_child(was)
		was.queue_free()
	var fig := TerrainFigure.new(STAND, Color(0.42, 0.36, 0.30), me_look, false, TerrainFigure.face_of(TerrainFigure.FACE_KEPT))
	fig.name = "Arm"
	fig.pick.visible = false
	held.add_child(fig)
	# As it stands with the pick raised to strike: both hands closed round a handle.
	fig.player.play(TerrainFigure.DIG)
	fig.player.seek(arm_clip_at, true)
	fig.player.pause()
	fig.carry()
	var bones := fig.bones
	var in_fig := fig.global_transform.affine_inverse() * bones.global_transform
	var hand := in_fig * bones.get_bone_global_pose(bones.find_bone("hand_r"))
	var elbow := in_fig * bones.get_bone_global_pose(bones.find_bone("lowerarm_r"))
	# Where a handle lies in a closed hand: through the middle of the ring its middle finger makes, square to
	# it. This one is held some way up from the butt, and from whichever side (and whichever way up) brings the
	# forearm in from the bottom right of the picture.
	var ring: Array[Vector3] = []
	for joint in ["middle_01_r", "middle_02_r", "middle_03_r"]:
		ring.append((in_fig * bones.get_bone_global_pose(bones.find_bone(joint))).origin)
	ring.append(ring[2] + (ring[2] - ring[1]) * 0.8) # (the tip of the finger: this body has no bone there)
	var through := (ring[0] + ring[1] + ring[2] + ring[3]) / 4.0
	var along := (ring[1] - ring[0]).cross(ring[2] - ring[1]).normalized()
	var from := Vector3(0.22, -0.62, 0.75).normalized()
	var best := -2.0
	for way in [1.0, -1.0]:
		var side: Vector3 = (along * way).cross(Vector3.RIGHT).normalized()
		var grip := Transform3D(Basis(side, along * way, side.cross(along * way)), through)
		for deg in (range(0, 360, 5) if arm_turn < 0.0 else [arm_turn]):
			var up := Transform3D(Basis(Vector3.UP, deg_to_rad(deg)), Vector3(0.0, arm_up, 0.0))
			var stood: Transform3D = tool.transform * up * grip.affine_inverse()
			var lies := (stood * elbow.origin - stood * hand.origin).normalized().dot(from)
			if lies > best:
				best = lies
				fig.transform = stood
	var paint: Shader = load("res://scripts/terrain_arm.gdshader")
	for part in fig.meshes:
		var what := String(part.name)
		if not (what == "body" or (fig.top_piece != "" and what.begins_with(fig.top_piece)) or what.begins_with("hands")) or part.skin == null:
			part.visible = false
			continue
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		part.extra_cull_margin = 8.0
		# The bones of that forearm and hand, as this mesh numbers them: they come together.
		var lo := 1000
		var hi := -1
		var forearm := -1
		for b in part.skin.get_bind_count():
			var named := String(part.skin.get_bind_name(b))
			if named == "":
				named = bones.get_bone_name(part.skin.get_bind_bone(b))
			if named.ends_with("_r") and not (named.contains("clavicle") or named.contains("upperarm") or named.contains("thigh") or named.contains("calf") or named.contains("foot") or named.contains("ball")):
				lo = mini(lo, b)
				if named == "lowerarm_r":
					forearm = b
				hi = maxi(hi, b)
		for k in part.mesh.get_surface_count():
			var as_worn := part.get_surface_override_material(k)
			if as_worn == null:
				continue
			var mine := ShaderMaterial.new()
			mine.shader = paint
			if as_worn is ShaderMaterial:
				# Skin, or cloth in its dye.
				mine.set_shader_parameter("albedo_tex", as_worn.get_shader_parameter("albedo_tex"))
				mine.set_shader_parameter("normal_tex", as_worn.get_shader_parameter("normal_tex"))
				mine.set_shader_parameter("tint", as_worn.get_shader_parameter("tint") if what == "body" else as_worn.get_shader_parameter("dye"))
				mine.set_shader_parameter("dyed", 0.0 if what == "body" else 1.0)
				mine.set_shader_parameter("worn", int(as_worn.get_shader_parameter("worn")) if what == "body" else 0)
			else:
				mine.set_shader_parameter("albedo_tex", (as_worn as BaseMaterial3D).albedo_texture)
				mine.set_shader_parameter("normal_tex", (as_worn as BaseMaterial3D).normal_texture)
				mine.set_shader_parameter("tint", (as_worn as BaseMaterial3D).albedo_color)
			mine.set_shader_parameter("glove", 1.0 if what == "body" else 0.0)
			mine.set_shader_parameter("lo", lo)
			mine.set_shader_parameter("arm", forearm)
			mine.set_shader_parameter("hi", hi)
			part.set_surface_override_material(k, mine)

func _under_water() -> void:
	# With the eyes under, the world is close, green and dull to the ear.
	var now := water_over(camera.position) > 0.0
	if now == underwater:
		return
	underwater = now
	_air()
	if muffle >= 0:
		AudioServer.set_bus_effect_enabled(AudioServer.get_bus_index("World"), muffle, now)

# Who is owed a word for what is heard (the CC-BY recordings this game plays; `sounds/ambience/CREDITS.md` has
# every source). Shown with the help.
const CREDITS := "F2 shows who made what is seen and heard.\n"

# The whole of it, on a page of its own (F2). The recordings marked CC BY must be named wherever credits are
# shown; the rest is public domain and named because it is owed all the same.
const CREDITS_PAGE := """Seen

Ground, rock, bark and leaves: photographed materials from ambientCG and Poly Haven (CC0)
Plants, stones, the pick and the evening sky: scans from Poly Haven (CC0)
How a body moves: Universal Animation Library 1 and 2 by Quaternius (CC0)
People: MakeHuman and its community's clothes and hair (CC0; each maker is named in models/people/README.md)
Lettering: Alegreya and Uncial Antiqua (SIL Open Font License)

Heard

"riviere-river" by Glaneur de sons (freesound.org), CC BY 4.0
"light forest rain" by tim.kahn (freesound.org), CC BY 4.0
"Water Wading" by Motion_S (freesound.org), CC BY 4.0
Each excerpted, looped and levelled. Every other sound is a real recording in the public domain (CC0);
the sounds folder's CREDITS files name each one.

Built with Godot Engine (MIT)

Made by FintonLabs"""

func _help_line() -> void:
	if not help.visible:
		return
	var hours := int(day * 24.0)
	var company := "player %d, %d here, %d ms there and back\n" % [net["id"], people.size() + 1, roundi(net["round_trip"] * 1000.0 / 60.0)] if online and net["stage"] == "playing" else ""
	var hint := "" if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else "CLICK TO LOOK AROUND AND DIG   (Esc lets the mouse go)\n"
	help.text = CREDITS + company + hint + "%d fps at %d%%   %d triangles   %d blades   %d chunks to mesh   %02d:%02d   brush %.2f   fill %s   %s%s%s%s   %d%% shut in   on %s   %s   %s\nWASD walk  Shift run  Space jump, held at a wall climb it  Ctrl crouch  1-8 take up a tool or something to build with (B puts it away): Left click uses it, Right or Option+click digs  / turn blocks  [ ] brush  Tab make things and see skills  Enter say something (joined)  O clothes  Y trade (by the trader)  H (again for more) then a number: wave, dance, sit...\nJ boulder  V view  L lamp  , . time of day  K stop the clock  T weather  G bounce light  F fog  X eyes adapt  C finish  N camera motion  P sound  M map  R auto resolution  F1 hide" % [
		int(Engine.get_frames_per_second()), roundi(gov_scale * 100.0), total_triangles, blades, queue.size(), hours, int(day * 1440.0) % 60, brush, MATERIALS[fill_with],
		"swimming" if swimming else ("on ground" if on_ground else ("climbing" if climbing else "in the air")),
		"  crouching" if crouching else "",
		"  traced bounce light" if env.sdfgi_enabled else "",
		"  %d boulders" % boulders.size() if not boulders.is_empty() else "",
		int(shut * 100.0), last_step if last_step != "" else "nothing yet", weather_words(), moon_words()]
