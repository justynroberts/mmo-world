extends Node3D
## A patch of smooth ground to walk on, dig in and throw rocks about, with no server: the terrain
## crate through the extension, a first-person body, boulders, grass, sound that knows where it is,
## and the light the realistic look will be judged by.
##
##   scripts/build_godot.sh release
##   godot --path godot res://terrain_demo.tscn
##   godot --headless --path godot --script res://tools/check_terrain.gd     (checks it, nobody at the keys)
##
## Click to take the mouse, Esc to let it go.
##   W A S D   walk          Shift  run          Space  jump, and held at a ledge, climb it
##   Ctrl      crouch        V      first or third person
##   Left      dig           Right  fill         Middle smooth       Q  flatten
##   1-4       material (grass, soil, rock, sand)                    [ ]  brush size
##   B         throw a boulder                   L      lamp
##   , .       earlier and later in the day      G      bounce light (SDFGI)      F  fog
##   X         eyes adapt to the light           N      camera bob and dip        M  sound      F1  help

const ACROSS := 16        # chunks along each side of the ground: 16 units each at 0.5 unit voxels, 256 units
const UP_CHUNKS := 4      # chunks high: 64 units
const SEED := 7
const MESH_MS := 6.0      # how long a frame may spend meshing

# The body: a capsule, feet at `pos`.
const RADIUS := 0.35
const STAND := 1.8
const CROUCH := 1.0
const EYE_BELOW_TOP := 0.15
const WALK := 1.5
const RUN := 6.0
const CREEP := 1.0
const ACCEL := 14.0       # how fast it comes up to speed on the ground, units a second each second
const AIR_ACCEL := 3.0
const GRAVITY := 9.8
const JUMP := 4.4         # leaves the ground at this speed: about a unit high
const WALKABLE := 0.766   # the ground's normal must be at least this upright to stand on (40 degrees)
const SLIDES := 0.643     # and less upright than this, it cannot even be climbed (50 degrees)
const REACH := 6.0
const LEDGE_LOW := 0.6    # a ledge this far above the feet, or more, is climbed and not stepped onto
const LEDGE_HIGH := 2.05
const CLIMB_SECS := 0.55

# Boulders.
const BOULDERS_MOST := 48
const BOUNCE := 0.22      # how much of the speed into the ground comes back out
const ROLL_LOSS := 0.5    # share of speed lost a second while touching ground
const ROLL_GRIP := 0.3    # and what the ground takes off it besides, as a share of its weight: it stops on slopes gentler than 17 degrees
const THROW := 9.0

# Grass.
const GRASS_NEAR := 56.0  # chunks whose middle is nearer than this have grass
const GRASS_FAR := 72.0   # and further than this, lose it
const TUFTS_PER_VERTEX := 2

# Water.
const POND_SPOKES := 48
const WADE := 0.9         # deeper than this over the feet and it is swimming, not wading
const SWIM := 1.3
const SWIM_FAST := 2.2
const FLOATS_AT := 1.45   # how much of the body is under when it floats: head and shoulders out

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
var tuft: ArrayMesh
var grass_wait := 0.0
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

var water_y := 0.0                # the pond's level
var pond_at := Vector3.ZERO       # the middle of the pond, at its surface
var pond_shore := PackedFloat32Array() # how far out the shore is along each spoke from the middle
var water: MeshInstance3D
var swimming := false
var underwater := false           # the camera, not the body
var muffle := -1                  # which effect on the World bus dulls sound under water
var splash_sound: AudioStream
var wet_steps: Array = []

var settling: Array = []          # places where ground is still slumping, each {at, r, wait, calls}
var slumps := 0                   # how many rounds of slumping have moved ground

var day := 0.35                   # 0 midnight, 0.25 sunrise, 0.5 noon, 0.75 sunset
var sun: DirectionalLight3D
var sky_air: ProceduralSkyMaterial
var camera: Camera3D
var eyes: CameraAttributesPractical
var body: MeshInstance3D
var lamp: OmniLight3D
var env: Environment
var help: Label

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
		for kind in ["grass", "soil", "rock", "sand"]:
			for map in ["colour", "normal", "orh"]:
				material.set_shader_parameter("%s_%s" % [kind, map], load("%s%s_%s.jpg" % [TEXTURES, kind, map]))
	else:
		material.shader = load("res://scripts/terrain_demo.gdshader")
	grass_material = ShaderMaterial.new()
	grass_material.shader = load("res://scripts/terrain_grass.gdshader")
	tuft = _make_tuft()
	rock_material = StandardMaterial3D.new()
	rock_material.albedo_color = Color(0.36, 0.35, 0.33)
	rock_material.roughness = 0.9
	_make_sky()
	_make_body()
	_make_help()
	_make_sound()
	_set_day()
	_make_water()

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

# ---- the sky and the light ----

func _make_sky() -> void:
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 260.0
	sun.light_angular_distance = 0.6
	add_child(sun)

	env = Environment.new()
	var sky := Sky.new()
	sky_air = ProceduralSkyMaterial.new()
	sky_air.sun_angle_max = 12.0
	sky.sky_material = sky_air
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.set("tonemap_mode", 4) # AgX; 3 is ACES
	env.tonemap_white = 6.0
	env.sdfgi_enabled = true
	env.sdfgi_use_occlusion = true
	env.sdfgi_min_cell_size = 0.4
	env.ssao_enabled = true
	env.ssil_enabled = true
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.006
	env.volumetric_fog_albedo = Color(0.86, 0.9, 0.95)
	env.glow_enabled = true
	env.glow_intensity = 0.25
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

func _set_day() -> void:
	day = fposmod(day, 1.0)
	var turn := (day - 0.25) * TAU             # 0 at sunrise, a quarter turn at noon
	var height := sin(turn)                    # 1 overhead, 0 on the horizon, below it at night
	sun.rotation = Vector3(-turn, deg_to_rad(-48.0), 0.0)
	sun.light_energy = clampf(height * 4.0, 0.0, 1.25)
	sun.visible = sun.light_energy > 0.0
	var low := clampf(height * 3.0, 0.0, 1.0)
	sun.light_color = Color(1.0, 0.52, 0.28).lerp(Color(1.0, 0.96, 0.88), low)
	# The sky dims to deep blue at night and warms along the horizon at dawn and dusk.
	var light := clampf(height * 2.5 + 0.45, 0.04, 1.0)
	var horizon := Color(0.9, 0.55, 0.35).lerp(Color(0.66, 0.74, 0.82), low)
	sky_air.sky_top_color = Color(0.22, 0.38, 0.62) * light
	sky_air.sky_horizon_color = horizon * light
	sky_air.ground_horizon_color = horizon * light
	sky_air.ground_bottom_color = Color(0.2, 0.19, 0.17) * light
	env.volumetric_fog_albedo = Color(0.86, 0.9, 0.95) * maxf(light, 0.1)

func _ground_at(x: float, z: float) -> float:
	var top: float = UP_CHUNKS * terrain.chunk_size()
	var down: float = terrain.raycast(Vector3(x, top - 1.0, z), Vector3.DOWN, top)
	return top - 1.0 - maxf(down, 0.0)

func _make_water() -> void:
	# The hollow holds a pond. It is filled to just under where it would spill, and its shore is found
	# by walking out from the middle each way until the ground comes up out of the water.
	var size: float = ACROSS * terrain.chunk_size()
	pond_at = Vector3(size * 0.72, 0.0, size * 0.3)
	var bed := _ground_at(pond_at.x, pond_at.z)
	var spill := INF
	for k in POND_SPOKES:
		var way := Vector3(cos(k * TAU / POND_SPOKES), 0.0, sin(k * TAU / POND_SPOKES))
		var highest := -INF
		for step in range(1, 41):
			highest = maxf(highest, _ground_at(pond_at.x + way.x * step, pond_at.z + way.z * step))
		spill = minf(spill, highest)
	water_y = minf(bed + 2.2, spill - 0.3)
	pond_at.y = water_y
	pond_shore.resize(POND_SPOKES)
	for k in POND_SPOKES:
		var way := Vector3(cos(k * TAU / POND_SPOKES), 0.0, sin(k * TAU / POND_SPOKES))
		var out := 0.5
		while out < 60.0 and _ground_at(pond_at.x + way.x * out, pond_at.z + way.z * out) < water_y:
			out += 0.5
		pond_shore[k] = out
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
	var wet := ShaderMaterial.new()
	wet.shader = load("res://scripts/terrain_water.gdshader")
	water.material_override = wet
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	water.position = pond_at
	add_child(water)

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
	var dot := ColorRect.new()
	dot.color = Color(1.0, 1.0, 1.0, 0.7)
	dot.size = Vector2(3.0, 3.0)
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

func _mesh_now(c: Vector3i) -> void:
	var d: Dictionary = terrain.mesh(c)
	var mi: MeshInstance3D = meshes.get(c)
	if mi != null and mi.mesh != null:
		total_triangles -= int(mi.get_meta("triangles", 0))
	if d.is_empty():
		if mi != null:
			mi.queue_free()
			meshes.erase(c)
		_drop_grass(c)
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = d["vertices"]
	arrays[Mesh.ARRAY_NORMAL] = d["normals"]
	arrays[Mesh.ARRAY_COLOR] = d["colors"]
	arrays[Mesh.ARRAY_INDEX] = d["indices"]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	if mi == null:
		mi = MeshInstance3D.new()
		mi.material_override = material
		add_child(mi)
		meshes[c] = mi
	mi.mesh = mesh
	if mi.has_meta("bare"):
		mi.remove_meta("bare")
	mi.set_meta("triangles", int(d["triangles"]))
	total_triangles += int(d["triangles"])
	# Grass grows from the mesh, so ground that is dug or covered loses or gains it with the mesh.
	if grass.has(c) or _chunk_middle(c).distance_to(pos) < GRASS_NEAR:
		_grow_grass(c, d)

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

func _make_tuft() -> ArrayMesh:
	# Seven blades fanned from one root, each a thin triangle leaning out a little.
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var normals := PackedVector3Array()
	for i in 7:
		var a := i * TAU / 7.0 + 0.4 * sin(i * 12.9)
		var out := Vector3(cos(a), 0.0, sin(a))
		var across := Vector3(-sin(a), 0.0, cos(a)) * 0.028
		var root := out * (0.03 + 0.05 * absf(sin(i * 7.3)))
		var tall := 0.3 + 0.2 * absf(sin(i * 3.7))
		verts.append(root - across)
		verts.append(root + across)
		verts.append(root + out * 0.12 + Vector3.UP * tall)
		uvs.append(Vector2(0.0, 0.0))
		uvs.append(Vector2(1.0, 0.0))
		uvs.append(Vector2(0.5, 1.0))
		for k in 3:
			normals.append(Vector3.UP)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_NORMAL] = normals
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m

func _scatter(p: Vector3, k: int) -> float:
	# A repeatable number from 0 to 1 for a place, so grass is where it was after a remesh.
	return fposmod(sin(p.x * 127.1 + p.z * 311.7 + p.y * 74.7 + k * 19.19) * 43758.5453, 1.0)

func _drop_grass(c: Vector3i) -> void:
	var g: MultiMeshInstance3D = grass.get(c)
	if g != null:
		blades -= g.multimesh.instance_count * 7
		g.queue_free()
		grass.erase(c)

func _grow_grass(c: Vector3i, d: Dictionary) -> void:
	_drop_grass(c)
	var verts: PackedVector3Array = d["vertices"]
	var normals: PackedVector3Array = d["normals"]
	var colors: PackedColorArray = d["colors"]
	var spots: Array[Transform3D] = []
	var tints := PackedFloat32Array()
	for i in verts.size():
		# Only where the ground is grass, near enough level for it to hold, and not under the pond.
		if colors[i].r < 0.6 or normals[i].y < 0.8 or water_over(verts[i]) > 0.0:
			continue
		for k in TUFTS_PER_VERTEX:
			var v := verts[i]
			var at := v + Vector3(_scatter(v, k) - 0.5, 0.0, _scatter(v, k + 7) - 0.5) * 0.5
			at.y -= 0.04
			var size := 0.75 + 0.7 * _scatter(v, k + 13)
			var basis := Basis(Vector3.UP, _scatter(v, k + 23) * TAU).scaled(Vector3(size, size, size))
			spots.append(Transform3D(basis, at))
			tints.append(_scatter(v, k + 31))
	if spots.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = tuft
	mm.instance_count = spots.size()
	for i in spots.size():
		mm.set_instance_transform(i, spots[i])
		mm.set_instance_color(i, Color(tints[i], 1.0, 1.0))
	var g := MultiMeshInstance3D.new()
	g.multimesh = mm
	g.material_override = grass_material
	g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	g.visibility_range_end = GRASS_FAR
	add_child(g)
	grass[c] = g
	blades += spots.size() * 7

func _tend_grass(delta: float) -> void:
	# Grass comes and goes with distance, a chunk or two a look so it never costs a frame.
	grass_wait -= delta
	if grass_wait > 0.0 or not queue.is_empty():
		return
	grass_wait = 0.25
	var grown := 0
	# Nearest first, so what is underfoot is never the last to grow.
	var near: Array = meshes.keys()
	var from := pos
	near.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		return _chunk_middle(a).distance_squared_to(from) < _chunk_middle(b).distance_squared_to(from))
	for c in near:
		var far := _chunk_middle(c).distance_to(pos)
		if grass.has(c):
			if far > GRASS_FAR:
				_drop_grass(c)
		elif far < GRASS_NEAR and not meshes[c].has_meta("bare") and grown < 3:
			var d: Dictionary = terrain.mesh(c)
			if not d.is_empty():
				_grow_grass(c, d)
				grown += 1
			if not grass.has(c):
				meshes[c].set_meta("bare", true) # nothing grows here; do not look again until it is remeshed

# ---- input ----

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		yaw -= event.relative.x * 0.0024
		pitch = clampf(pitch - event.relative.y * 0.0024, -1.5, 1.5)
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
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
			KEY_F:
				env.volumetric_fog_enabled = not env.volumetric_fog_enabled
			KEY_X:
				eyes.auto_exposure_enabled = not eyes.auto_exposure_enabled
			KEY_N:
				camera_motion = not camera_motion
			KEY_M:
				sound_on = not sound_on
			KEY_B:
				throw_boulder(_eye() + _look() * 1.2, _look() * THROW + vel, randf_range(0.3, 0.65))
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
	return always_active or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED

func _look() -> Vector3:
	return Vector3(-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))

func _height() -> float:
	return CROUCH if crouching else STAND

func _eye() -> Vector3:
	return pos + Vector3.UP * (_height() - EYE_BELOW_TOP)

func _tools(delta: float) -> void:
	act_wait -= delta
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
	_boulders(delta)
	_settle()
	if climbing:
		_climb(delta)
		return
	# Until the ground under the feet is meshed there is still ground to stand on: the body asks the
	# terrain itself, not the mesh.
	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var wish := Vector3.ZERO
	if _active():
		if Input.is_physical_key_pressed(KEY_W):
			wish += forward
		if Input.is_physical_key_pressed(KEY_S):
			wish -= forward
		if Input.is_physical_key_pressed(KEY_D):
			wish += right
		if Input.is_physical_key_pressed(KEY_A):
			wish -= right
	if wish.length_squared() > 0.0:
		wish = wish.normalized()
	var jump := _active() and Input.is_physical_key_pressed(KEY_SPACE)

	# Crouching is at once; standing up needs the room.
	var want_crouch := Input.is_physical_key_pressed(KEY_CTRL)
	if want_crouch:
		crouching = true
	elif crouching and terrain.distance(pos + Vector3.UP * (STAND - RADIUS)) > RADIUS:
		crouching = false

	# A ledge ahead, with Space held: up onto it.
	if jump and not crouching and wish.dot(forward) > 0.5 and _ledge(forward):
		return

	# In water over the waist the body swims: it floats head out, goes the way it looks, and falls no more.
	var under := clampf(water_over(pos), 0.0, STAND)
	var was_swimming := swimming
	swimming = under > WADE and not (on_ground and under < FLOATS_AT - 0.15)
	if swimming:
		if not was_swimming and vel.y < -2.5:
			_play(splash_sound, clampf(-14.0 - vel.y * 1.5, -14.0, -2.0), randf_range(0.9, 1.05))
		_swim(delta, under, jump)
		return

	var speed := CREEP if crouching else (RUN if Input.is_physical_key_pressed(KEY_SHIFT) else WALK)
	# Wading is slow going, the more the deeper.
	speed *= 1.0 - 0.5 * clampf(under / WADE, 0.0, 1.0)
	var target := wish * speed
	var rate := ACCEL if on_ground else (AIR_ACCEL if wish != Vector3.ZERO else 0.0)
	vel.x = move_toward(vel.x, target.x, rate * delta)
	vel.z = move_toward(vel.z, target.z, rate * delta)
	if on_ground:
		# Pressed onto the ground, so walking downhill follows it instead of stepping off into the air.
		vel.y = -2.0
		if jump and not crouching:
			vel.y = JUMP
			on_ground = false
	else:
		vel.y -= GRAVITY * delta

	var was_on_ground := on_ground
	var falling := -vel.y
	# In short steps, so a fast fall cannot pass through a thin roof.
	var n := clampi(int(ceil(vel.length() * delta / (RADIUS * 0.5))), 1, 8)
	for i in n:
		pos += vel * (delta / n)
		_collide()

	if settling.size() > 0 and on_ground:
		stride = minf(stride, 0.5) # ground moving underfoot is not a footstep
	if on_ground and not was_on_ground and falling > 3.0:
		# Landed: the knees take it, and it is heard.
		fall_speed = falling
		dip_vel = -minf(falling * 0.22, 2.2)
		_footstep(clampf(-16.0 + falling, -16.0, -3.0), 0.85)
		stride = 0.0
	if on_ground:
		var pace := Vector2(vel.x, vel.z).length()
		stride += pace * delta
		bob += pace * delta
		# A step every 0.7 units at a walk, lengthening to 1.2 at a run.
		if stride > lerpf(0.7, 1.2, clampf((pace - WALK) / (RUN - WALK), 0.0, 1.0)):
			stride = 0.0
			_footstep(lerpf(-17.0, -8.0, clampf(pace / RUN, 0.0, 1.0)) - (6.0 if crouching else 0.0), 1.0)

func _swim(delta: float, under: float, up_key: bool) -> void:
	crouching = false
	var fast := Input.is_physical_key_pressed(KEY_SHIFT)
	var want := Vector3.ZERO
	if _active():
		var look := _look()
		var side := Vector3(cos(yaw), 0.0, -sin(yaw))
		if Input.is_physical_key_pressed(KEY_W):
			want += look
		if Input.is_physical_key_pressed(KEY_S):
			want -= look
		if Input.is_physical_key_pressed(KEY_D):
			want += side
		if Input.is_physical_key_pressed(KEY_A):
			want -= side
		if up_key:
			want += Vector3.UP
		if Input.is_physical_key_pressed(KEY_CTRL):
			want -= Vector3.UP
	if want.length_squared() > 0.0:
		want = want.normalized()
	var aim := want * (SWIM_FAST if fast else SWIM)
	vel.x = move_toward(vel.x, aim.x, 5.0 * delta)
	vel.z = move_toward(vel.z, aim.z, 5.0 * delta)
	# Up and down only when asked: otherwise that is the water's business.
	if absf(want.y) > 0.01:
		vel.y = move_toward(vel.y, aim.y, 5.0 * delta)
	# It floats: pushed up while more of it is under than floats, let down when less, so it bobs to rest.
	vel.y += (under - FLOATS_AT) * 9.0 * delta
	vel.y *= maxf(1.0 - 2.2 * delta, 0.0)
	# Nothing swims up out of the water into the air.
	if under < FLOATS_AT and vel.y > 0.0 and want.y > 0.0:
		vel.y = minf(vel.y, (FLOATS_AT - under) * -2.0 + 0.6)
	var n := clampi(int(ceil(vel.length() * delta / (RADIUS * 0.5))), 1, 8)
	for i in n:
		pos += vel * (delta / n)
		_collide()
	bob += vel.length() * delta * 0.5

func _collide() -> void:
	var h := _height()
	on_ground = false
	# The feet. On ground that can be stood on they are lifted straight up, never pushed sideways,
	# so standing on a slope is standing still. On steeper ground they are pushed out and slide.
	var feet := pos + Vector3.UP * RADIUS
	var d: float = terrain.distance(feet)
	if d < RADIUS + 0.06:
		var n: Vector3 = terrain.normal(feet)
		if n.y >= WALKABLE and vel.y <= 0.0:
			pos.y += maxf(RADIUS - d, 0.0) / n.y
			on_ground = true
		elif d < RADIUS:
			var out: Vector3 = terrain.push_out(feet, RADIUS)
			pos += out - feet
			# Too steep to stand on: what speed goes into the slope is lost, the rest carries it down.
			var into := vel.dot(n)
			if into < 0.0:
				vel -= n * into
			if n.y >= SLIDES and vel.y <= 0.0:
				on_ground = true
	# The middle and the head: walls and roofs.
	for up in [h * 0.5, h - RADIUS]:
		if up <= RADIUS:
			continue
		var c: Vector3 = pos + Vector3.UP * up
		var moved: Vector3 = terrain.push_out(c, RADIUS)
		if moved != c:
			var push := moved - c
			pos += push
			var pn := push.normalized()
			var into2 := vel.dot(pn)
			if into2 < 0.0:
				vel -= pn * into2
	# Off the bottom of the world: back to the top.
	if pos.y < -40.0:
		pos.y = UP_CHUNKS * terrain.chunk_size()
		vel = Vector3.ZERO

func _ledge(forward: Vector3) -> bool:
	# Something in the way at chest height, a top to it within reach, and room to stand on that top.
	if terrain.distance(pos + Vector3.UP * 1.1 + forward * 0.6) > 0.25:
		return false
	var over := pos + forward * 0.8 + Vector3.UP * (LEDGE_HIGH + 0.4)
	if terrain.distance(over) < 0.0:
		return false
	var down: float = terrain.raycast(over, Vector3.DOWN, LEDGE_HIGH + 0.4)
	if down < 0.0:
		return false
	var top := over.y - down
	var rise := top - pos.y
	if rise < LEDGE_LOW or rise > LEDGE_HIGH:
		return false
	var stand := Vector3(over.x, top + 0.03, over.z)
	if terrain.normal(stand + Vector3.UP * RADIUS).y < WALKABLE:
		return false
	if terrain.distance(stand + Vector3.UP * (STAND - RADIUS)) < RADIUS:
		return false
	climbing = true
	climb_from = pos
	climb_to = stand
	climb_t = 0.0
	vel = Vector3.ZERO
	return true

func _climb(delta: float) -> void:
	# Up first, then forward: the path hands and knees take.
	climb_t = minf(climb_t + delta / CLIMB_SECS, 1.0)
	var up := smoothstep(0.0, 0.7, climb_t)
	var along := smoothstep(0.45, 1.0, climb_t)
	pos = Vector3(lerpf(climb_from.x, climb_to.x, along), lerpf(climb_from.y, climb_to.y, up), lerpf(climb_from.z, climb_to.z, along))
	if climb_t >= 1.0:
		climbing = false
		climbs += 1
		on_ground = true
		dip_vel = -0.6
		_footstep(-10.0, 0.9)

# ---- boulders ----

func throw_boulder(at: Vector3, speed: Vector3, r: float) -> Dictionary:
	if boulders.size() >= BOULDERS_MOST:
		var old: Dictionary = boulders.pop_front()
		old["node"].queue_free()
	var node := MeshInstance3D.new()
	var ball := SphereMesh.new()
	ball.radius = r
	ball.height = r * 2.0
	ball.radial_segments = 14
	ball.rings = 8
	node.mesh = ball
	node.material_override = rock_material
	# No two stones the same shape.
	node.scale = Vector3(1.0, randf_range(0.82, 1.0), randf_range(0.88, 1.0))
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
	_tend_grass(delta)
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
	env.fog_enabled = now
	env.fog_light_color = Color(0.05, 0.16, 0.15)
	env.fog_density = 0.14
	if muffle >= 0:
		AudioServer.set_bus_effect_enabled(AudioServer.get_bus_index("World"), muffle, now)

func _help_line() -> void:
	if not help.visible:
		return
	var hours := int(day * 24.0)
	help.text = "%d fps   %d triangles   %d blades   %d chunks to mesh   %02d:%02d   brush %.2f   fill %s   %s%s%s%s   %d%% shut in   on %s\nWASD walk  Shift run  Space jump or climb  Ctrl crouch  Left dig  Right fill  Middle smooth  Q flatten  1-4 material  [ ] brush\nB boulder  V view  L lamp  , . time of day  G bounce light  F fog  X eyes adapt  N camera motion  M sound  F1 hide" % [
		int(Engine.get_frames_per_second()), total_triangles, blades, queue.size(), hours, int(day * 1440.0) % 60, brush, MATERIALS[fill_with],
		"swimming" if swimming else ("on ground" if on_ground else ("climbing" if climbing else "in the air")),
		"  crouching" if crouching else "",
		"  bounce light off" if not env.sdfgi_enabled else "",
		"  %d boulders" % boulders.size() if not boulders.is_empty() else "",
		int(shut * 100.0), last_step if last_step != "" else "nothing yet"]
