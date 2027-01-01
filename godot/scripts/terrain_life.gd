extends Node3D
# Small life about the player, for the eye only: butterflies low over the grass by day, and a few birds wheeling
# high up. Nothing here is known to the server, and none of it can be touched.

const BUTTERFLIES := 16
const BIRDS := 7
const NEAR := 34.0 # a butterfly further off than this is let go and another found nearer

const FIREFLIES := 56
const MOTHS := 6
var flutter: MultiMeshInstance3D
var glow: MultiMeshInstance3D       # fireflies: out at dusk and by night over dry ground, in fair weather
var glow_home := PackedVector3Array()
var glow_out := 0.0
var moths: MultiMeshInstance3D      # round a lamp carried at night
var moths_out := 0.0
const DRAGONFLIES := 10
var darts: MultiMeshInstance3D      # dragonflies: by day over still or slow water
var dart_at := PackedVector3Array()
var dart_to := PackedVector3Array()
var dart_wait := PackedFloat32Array()
var dart_face := PackedVector3Array()
var darts_out := 0.0
var flock: MultiMeshInstance3D
var at := PackedVector3Array()      # where each butterfly is
var going := PackedVector3Array()   # and which way it goes
var ground := PackedFloat32Array()  # the ground under it, asked for now and then
var turn_in := PackedFloat32Array() # seconds until it thinks again
var out := 0.0                      # how much of them there is: 1 on a fair day, 0 by night or in rain
var wheel := 0.0
var middle := Vector3.ZERO          # what the birds wheel about
var rng := RandomNumberGenerator.new()

func _ready() -> void:
	rng.seed = 77
	flutter = _many(_wings(0.042, 0.038), "res://scripts/terrain_butterfly.gdshader", BUTTERFLIES)
	flock = _many(_wings(0.8, 0.24), "res://scripts/terrain_bird.gdshader", BIRDS)
	var spot := QuadMesh.new()
	spot.size = Vector2(0.5, 0.5)
	glow = _many(spot, "res://scripts/terrain_firefly.gdshader", FIREFLIES)
	glow_home.resize(FIREFLIES)
	for i in FIREFLIES:
		glow_home[i] = Vector3(INF, 0.0, 0.0)
		glow.multimesh.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), rng.randf(), rng.randf()))
	moths = _many(_wings(0.03, 0.026), "res://scripts/terrain_butterfly.gdshader", MOTHS)
	for i in MOTHS:
		moths.multimesh.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), rng.randf(), rng.randf() * 0.39)) # pale ones
	darts = _many(_wings(0.075, 0.07), "res://scripts/terrain_dragonfly.gdshader", DRAGONFLIES)
	dart_at.resize(DRAGONFLIES); dart_to.resize(DRAGONFLIES); dart_wait.resize(DRAGONFLIES); dart_face.resize(DRAGONFLIES)
	for i in DRAGONFLIES:
		dart_at[i] = Vector3(INF, 0.0, 0.0)
		dart_face[i] = Vector3.FORWARD
		darts.multimesh.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), rng.randf(), rng.randf()))
	at.resize(BUTTERFLIES)
	going.resize(BUTTERFLIES)
	ground.resize(BUTTERFLIES)
	turn_in.resize(BUTTERFLIES)
	for i in BUTTERFLIES:
		at[i] = Vector3(INF, 0.0, 0.0)
		flutter.multimesh.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), rng.randf(), rng.randf()))
	for i in BIRDS:
		flock.multimesh.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), rng.randf(), rng.randf()))

func _many(mesh: Mesh, shader: String, count: int) -> MultiMeshInstance3D:
	var material := ShaderMaterial.new()
	material.shader = load(shader)
	mesh.surface_set_material(0, material)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = count
	var g := MultiMeshInstance3D.new()
	g.multimesh = mm
	g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	g.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	g.custom_aabb = AABB(Vector3(-400.0, -200.0, -400.0), Vector3(800.0, 400.0, 800.0))
	g.visible = false
	add_child(g)
	return g

func _wings(half: float, deep: float) -> ArrayMesh:
	# Two wings, hinged along the body (which lies along z): the shader beats them. UV.x is -1 at the left tip and
	# 1 at the right, UV.y runs along the body.
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	for side in [-1.0, 1.0]:
		var base := verts.size()
		for corner in [Vector2(0.0, -1.0), Vector2(1.0, -1.0), Vector2(1.0, 1.0), Vector2(0.0, 1.0)]:
			verts.append(Vector3(corner.x * half * side, 0.0, corner.y * deep))
			uvs.append(Vector2(corner.x * side, corner.y * 0.5 + 0.5))
			normals.append(Vector3.UP)
		indices.append_array([base, base + 1, base + 2, base, base + 2, base + 3])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m

# The night's own: fireflies over the grass, and moths come to a lamp.
func _night(delta: float, demo: Node3D) -> void:
	var sky: Dictionary = demo.sky_now
	var dark := 1.0 - smoothstep(-0.1, 0.04, demo.sun_high)
	var fair := (1.0 - smoothstep(0.02, 0.2, float(sky["rain"]))) * (1.0 - smoothstep(0.45, 0.75, float(sky["wind"])))
	fair *= 1.0 - smoothstep(0.05, 0.3, float(sky["fallout"]) + float(sky["ether"]))
	if demo.underwater or demo.inside > 0.3 or not demo.country:
		fair = 0.0
	glow_out = move_toward(glow_out, dark * fair, delta * 0.15)
	glow.visible = glow_out > 0.01
	var me: Vector3 = demo.pos
	if glow.visible:
		(glow.multimesh.mesh.surface_get_material(0) as ShaderMaterial).set_shader_parameter("out_now", glow_out)
		var now := Time.get_ticks_msec() * 0.001
		var looked := 0
		for i in FIREFLIES:
			var h := glow_home[i]
			if (not is_finite(h.x) or Vector2(h.x - me.x, h.z - me.z).length() > 42.0) and looked < 3:
				# Another, somewhere round about: over dry ground, and low over it. (A few looked for a frame.)
				looked += 1
				var a := rng.randf() * TAU
				var far := rng.randf_range(5.0, 38.0)
				h = Vector3(me.x + cos(a) * far, 0.0, me.z + sin(a) * far)
				h.y = demo.terrain.land_height(h.x, h.z)
				if demo.water_over(h) > 0.0 or absf(h.y - me.y) > 12.0:
					h = Vector3(INF, 0.0, 0.0)
				else:
					h.y += rng.randf_range(0.3, 1.9)
				glow_home[i] = h
			if not is_finite(h.x):
				glow.multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
				continue
			# A slow wandering about where it lives.
			var p := h + Vector3(sin(now * 0.31 + i * 1.7) * 1.6 + sin(now * 0.83 + i) * 0.5, sin(now * 0.47 + i * 2.3) * 0.35, cos(now * 0.27 + i * 0.9) * 1.6 + cos(now * 0.71 + i * 3.1) * 0.5)
			glow.multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, p - me))
	# Moths: to a lamp lit in the open after dark.
	var lamp: OmniLight3D = demo.lamp
	moths_out = move_toward(moths_out, dark * fair if lamp.visible else 0.0, delta * 0.25)
	moths.visible = moths_out > 0.01
	if moths.visible:
		var now := Time.get_ticks_msec() * 0.001
		var show := int(ceilf(MOTHS * moths_out))
		for i in MOTHS:
			if i >= show:
				moths.multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
				continue
			# Round and round it, in and out, never still.
			var a := now * (2.1 + i * 0.37) * (1.0 if i % 2 == 0 else -1.0) + i * 1.1
			var ring := 0.45 + 0.3 * sin(now * 1.3 + i * 2.0)
			var p := lamp.global_position + Vector3(cos(a) * ring, 0.1 + 0.25 * sin(now * 2.7 + i * 1.9), sin(a) * ring)
			var ahead := Vector3(-sin(a), 0.0, cos(a)) * (1.0 if i % 2 == 0 else -1.0)
			moths.multimesh.set_instance_transform(i, Transform3D(Basis.looking_at(ahead, Vector3.UP), p - me))

# Dragonflies: each hangs over the water, darts to another place over it, and hangs again.
func _over_water(delta: float, demo: Node3D, fair: float) -> void:
	darts_out = move_toward(darts_out, fair, delta * 0.2)
	darts.visible = darts_out > 0.01
	if not darts.visible:
		return
	var me: Vector3 = demo.pos
	var looked := 0
	for i in DRAGONFLIES:
		var p := dart_at[i]
		if not is_finite(p.x) or Vector2(p.x - me.x, p.z - me.z).length() > 46.0:
			dart_at[i] = Vector3(INF, 0.0, 0.0)
			darts.multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
			if looked >= 2:
				continue
			looked += 1
			p = _water_near(demo, me, 40.0)
			if not is_finite(p.x):
				continue
			dart_at[i] = p
			dart_to[i] = p
			dart_wait[i] = rng.randf_range(0.5, 2.5)
		var to := dart_to[i]
		if p.distance_to(to) < 0.05:
			dart_wait[i] -= delta
			if dart_wait[i] <= 0.0:
				# Off to another place over the water, not far; if there is none that way, it stays.
				var next := _water_near(demo, p, 7.0)
				if is_finite(next.x):
					dart_to[i] = next
				dart_wait[i] = rng.randf_range(0.6, 3.0)
		else:
			var way := to - p
			dart_face[i] = Vector3(way.x, 0.0, way.z).normalized() if Vector2(way.x, way.z).length() > 0.01 else dart_face[i]
			p = p.move_toward(to, 6.5 * delta)
		dart_at[i] = p
		var hang := Vector3(0.0, sin(Time.get_ticks_msec() * 0.006 + i * 2.1) * 0.03, 0.0)
		darts.multimesh.set_instance_transform(i, Transform3D(Basis.looking_at(dart_face[i], Vector3.UP), p + hang - me))

## A place just over water within `far` of a point, or none found this time.
func _water_near(demo: Node3D, from: Vector3, far: float) -> Vector3:
	var a := rng.randf() * TAU
	var r := rng.randf_range(2.0, far)
	var x := from.x + cos(a) * r
	var z := from.z + sin(a) * r
	var h: float = demo.terrain.land_height(x, z)
	var deep: float = demo.water_over(Vector3(x, h, z))
	if deep < 0.15 or deep > 6.0:
		return Vector3(INF, 0.0, 0.0) # dry, or far out over deep water: they keep to the margins
	return Vector3(x, h + deep + rng.randf_range(0.25, 0.9), z)

func tend(delta: float, demo: Node3D) -> void:
	position = demo.pos
	_night(delta, demo)
	# They are out on a fair day: not by night, in rain, in much wind, under ground or under water.
	var sky: Dictionary = demo.sky_now
	var fair := smoothstep(0.1, 0.25, demo.sun_high) * (1.0 - smoothstep(0.02, 0.2, float(sky["rain"]))) * (1.0 - smoothstep(0.5, 0.8, float(sky["wind"])))
	fair *= 1.0 - smoothstep(0.05, 0.3, float(sky["fallout"]) + float(sky["ether"]))
	if demo.underwater or demo.inside > 0.3 or not demo.country:
		fair = 0.0
	out = move_toward(out, fair, delta * 0.2)
	_over_water(delta, demo, fair)
	flutter.visible = out > 0.01
	flock.visible = out > 0.01
	if out <= 0.01:
		return
	var me: Vector3 = demo.pos
	position = me # they are all placed from here, so the box they are looked for in goes with the player
	var show := int(ceilf(BUTTERFLIES * out))
	for i in BUTTERFLIES:
		var p := at[i]
		if i >= show:
			flutter.multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
			at[i] = Vector3(INF, 0.0, 0.0)
			continue
		if not is_finite(p.x) or Vector2(p.x - me.x, p.z - me.z).length() > NEAR:
			# Another, somewhere round about, over dry ground.
			var a := rng.randf() * TAU
			var far := rng.randf_range(9.0, NEAR - 4.0)
			p = Vector3(me.x + cos(a) * far, 0.0, me.z + sin(a) * far)
			var h: float = demo.terrain.land_height(p.x, p.z)
			if demo.water_over(Vector3(p.x, h, p.z)) > 0.0 or absf(h - me.y) > 14.0:
				at[i] = Vector3(INF, 0.0, 0.0)
				flutter.multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
				continue
			ground[i] = h
			p.y = h + rng.randf_range(0.4, 1.3)
			going[i] = Vector3(cos(a + 1.9), 0.0, sin(a + 1.9))
			turn_in[i] = 0.0
		turn_in[i] -= delta
		if turn_in[i] <= 0.0:
			# A butterfly's way is never straight for long.
			turn_in[i] = rng.randf_range(0.35, 1.1)
			var way := going[i].rotated(Vector3.UP, rng.randf_range(-1.3, 1.3))
			ground[i] = demo.terrain.land_height(p.x, p.z)
			var want := ground[i] + 0.35 + rng.randf() * 1.2
			way.y = clampf((want - p.y) * 0.9, -0.7, 0.7)
			going[i] = way
		var speed := 1.5 + 0.6 * sin(Time.get_ticks_msec() * 0.004 + i)
		p += going[i] * speed * delta
		p.y = maxf(p.y, ground[i] + 0.2)
		at[i] = p
		var ahead := Vector3(going[i].x, 0.0, going[i].z).normalized()
		flutter.multimesh.set_instance_transform(i, Transform3D(Basis.looking_at(ahead, Vector3.UP), p - me))
	# The birds wheel about a point that keeps slowly ahead of the player, each on its own ring.
	wheel += delta
	var lead := Vector3(me.x + cos(wheel * 0.013) * 90.0, me.y + 46.0, me.z + sin(wheel * 0.017) * 90.0)
	middle = lead if middle == Vector3.ZERO or middle.distance_to(lead) > 400.0 else middle.lerp(lead, 1.0 - exp(-delta * 0.3))
	for i in BIRDS:
		var ring := 16.0 + i * 5.5
		var a := wheel * (0.22 + 0.02 * (i % 3)) + i * 0.9
		var p := middle + Vector3(cos(a) * ring, sin(wheel * 0.11 + i * 1.7) * 7.0 + i * 1.6, sin(a) * ring * 0.8)
		var ahead := Vector3(-sin(a) * ring, 0.0, cos(a) * ring * 0.8).normalized()
		# Banked into the turn.
		var banked := Basis.looking_at(ahead, Vector3.UP).rotated(ahead, -0.35)
		flock.multimesh.set_instance_transform(i, Transform3D(banked.scaled(Vector3.ONE * out), p - me))
