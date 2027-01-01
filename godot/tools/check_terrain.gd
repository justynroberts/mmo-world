extends SceneTree
## Runs the terrain demo with nobody at the keys and checks that it holds together: the ground is
## made and meshed and grass grows on it, the body lands, stands still, walks (and is heard to), jumps,
## crouches, climbs a ledge, falls into a hole dug under it and is pushed out of ground filled over it;
## ground is flattened, boulders roll and come to rest, a pit in sand falls in, the body swims in the
## pond, the day turns to night, and in the cave the body stands under a roof, shut in, with the
## camera out of the rock.
##   scripts/build_godot.sh release
##   godot --headless --path godot --script res://tools/check_terrain.gd
## Prints a line per check and exits with the number that failed.
var fails := 0
var demo

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, what: String) -> void:
	print(("ok    " if ok else "FAIL  ") + what)
	if not ok:
		fails += 1

func _frames(n: int) -> void:
	for i in n:
		await physics_frame

func _key(code: Key, down: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = down
	Input.parse_input_event(ev)
	Input.flush_buffered_events()

func _steepest(t, at: Vector3, r: float) -> float:
	# The steepest rise over run of the ground within `r` of a point, sampled every half unit.
	var n := int(r * 4.0) + 1
	var h := PackedFloat32Array()
	h.resize(n * n)
	for j in n:
		for i in n:
			var p := Vector3(at.x - r + i * 0.5, at.y + 8.0, at.z - r + j * 0.5)
			h[j * n + i] = p.y - float(t.raycast(p, Vector3.DOWN, 30.0))
	var worst := 0.0
	for j in n:
		for i in n - 1:
			worst = maxf(worst, absf(h[j * n + i] - h[j * n + i + 1]) / 0.5)
			worst = maxf(worst, absf(h[i * n + j] - h[(i + 1) * n + j]) / 0.5)
	return worst

func _run() -> void:
	demo = load("res://terrain_demo.tscn").instantiate()
	demo.square_asked = not "--country" in OS.get_cmdline_user_args() # these are of the square unless told otherwise
	root.add_child(demo)
	await process_frame
	if demo.terrain == null:
		print("FAIL  the extension did not load")
		quit(1)
		return
	demo.always_active = true
	var t = demo.terrain
	var size0: float = demo.ACROSS * t.chunk_size()
	var top0: float = demo.UP_CHUNKS * t.chunk_size()

	# The ground.
	_check(t.dense_chunks() > 50, "the ground is made: %d chunks hold a surface" % t.dense_chunks())
	var guard := 0
	while not demo.queue.is_empty() and guard < 20000:
		await process_frame
		guard += 1
	_check(demo.queue.is_empty(), "every chunk is meshed (%d frames)" % guard)
	_check(demo.total_triangles > 200000, "the mesh is there: %d triangles in %d chunks" % [demo.total_triangles, demo.meshes.size()])
	var one: Dictionary = t.mesh(demo.meshes.keys()[0])
	_check(one["vertices"].size() == one["normals"].size() and one["vertices"].size() == one["colors"].size() and one["indices"].size() % 3 == 0, "a chunk's arrays agree with each other")

	# Landing and standing.
	await _frames(240)
	_check(demo.on_ground, "the body lands")
	var feet: float = t.distance(demo.pos + Vector3.UP * demo.RADIUS)
	_check(absf(feet - demo.RADIUS) < 0.1, "its feet are on the surface, not in it or over it (%.3f)" % (feet - demo.RADIUS))
	var before: Vector3 = demo.pos
	await _frames(180)
	_check(before.distance_to(demo.pos) < 0.02, "standing still on a slope it stays put (moved %.4f)" % before.distance_to(demo.pos))

	# Walking, towards the cave's mouth (east).
	before = demo.pos
	_key(KEY_W, true)
	await _frames(180)
	_key(KEY_W, false)
	var walked := Vector2(demo.pos.x - before.x, demo.pos.z - before.z).length()
	_check(walked > demo.WALK * 3.0 * 0.6 and walked < demo.WALK * 3.0 * 1.05, "three seconds' walk is about %.1f units (%.2f)" % [demo.WALK * 3.0, walked])
	_check(demo.pos.x > before.x + 1.0, "and it went the way it faced")
	await _frames(60)
	_check(Vector2(demo.vel.x, demo.vel.z).length() < 0.05, "it stops when the key is let go")
	_check(demo.steps_taken >= 4 and demo.steps_taken <= 9, "its footsteps are heard: %d in three seconds, on %s" % [demo.steps_taken, demo.last_step])
	_check(demo.shut < 0.3, "out here it is not shut in (%.2f)" % demo.shut)
	_check(demo.grass.size() > 3 and demo.blades > 20000, "grass grows near by: %d blades over %d chunks" % [demo.blades, demo.grass.size()])

	# Running.
	before = demo.pos
	_key(KEY_W, true)
	_key(KEY_SHIFT, true)
	await _frames(60)
	_key(KEY_W, false)
	_key(KEY_SHIFT, false)
	var ran := Vector2(demo.pos.x - before.x, demo.pos.z - before.z).length()
	_check(ran > walked * 0.9, "a second's run covers more than a second's walk (%.2f)" % ran)
	await _frames(60)

	# Jumping.
	var y0: float = demo.pos.y
	var highest := y0
	_key(KEY_SPACE, true)
	await _frames(3)
	_key(KEY_SPACE, false)
	for i in 120:
		await physics_frame
		highest = maxf(highest, demo.pos.y)
	_check(highest - y0 > 0.6 and highest - y0 < 1.4, "a jump rises about a unit (%.2f)" % (highest - y0))
	_check(demo.on_ground, "and lands again")

	# Crouching.
	_key(KEY_CTRL, true)
	await _frames(5)
	_check(demo.crouching and demo._height() == demo.CROUCH, "Ctrl crouches")
	_key(KEY_CTRL, false)
	await _frames(5)
	_check(not demo.crouching, "and it stands again where there is room")

	# Flattening: a floor at the feet's own height, out to either side.
	var here: Vector3 = demo.pos
	for i in 8:
		demo._edited(t.flatten(here, 4.0, 1, 1.0))
	await _frames(30)
	var worst := 0.0
	for off in [Vector3(2.0, 0.0, 0.0), Vector3(-2.0, 0.0, 0.0), Vector3(0.0, 0.0, 2.0), Vector3(0.0, 0.0, -2.0), Vector3(1.4, 0.0, 1.4)]:
		var from: Vector3 = here + off + Vector3.UP * 5.0
		worst = maxf(worst, absf(from.y - float(t.raycast(from, Vector3.DOWN, 12.0)) - here.y))
	_check(worst < 0.15, "flattened ground is level (%.3f out at worst)" % worst)
	_check(demo.on_ground, "and the body still stands on it")

	# A ledge: a block of ground too high to jump, climbed with Space held.
	here = demo.pos
	demo.yaw = -PI / 2.0
	for i in 3:
		for j in 3:
			demo._edited(t.fill(here + Vector3(2.6 + i * 0.9, 0.5, (j - 1) * 0.9), 1.35, 2))
	var block: float = here.y + 5.0 - float(t.raycast(here + Vector3(3.2, 5.0, 0.0), Vector3.DOWN, 12.0)) - here.y
	_check(block > 1.3 and block < 2.0, "a block %.2f high stands ahead" % block)
	_key(KEY_W, true)
	await _frames(150)
	_check(demo.pos.y < here.y + 0.6, "walking at it does not get up it")
	_key(KEY_SPACE, true)
	await _frames(150)
	_key(KEY_SPACE, false)
	_key(KEY_W, false)
	await _frames(120)
	_check(demo.climbs >= 1 and demo.pos.y > here.y + block - 0.3 and demo.on_ground, "with Space held it climbs onto it (%.2f up, %d climbs)" % [demo.pos.y - here.y, demo.climbs])

	# Boulders: thrown, they fall, roll and come to rest on the ground; dropped on one another they part.
	var b1: Dictionary = demo.throw_boulder(demo._eye() + Vector3(1.5, 0.5, 0.0), Vector3(7.0, 3.0, 0.5), 0.5)
	var b2: Dictionary = demo.throw_boulder(demo._eye() + Vector3(1.5, 3.0, 0.0), Vector3(7.0, 3.0, 0.5), 0.4)
	await _frames(60)
	_check(b1["pos"].distance_to(demo._eye()) > 3.0, "a thrown boulder flies (%.1f away after a second)" % b1["pos"].distance_to(demo._eye()))
	var waited := 0
	while not (b1["still"] and b2["still"]) and waited < 1800:
		await physics_frame
		waited += 1
	_check(b1["still"] and b2["still"], "boulders come to rest (%.1f seconds)" % (waited / 60.0))
	var rest: float = t.distance(b1["pos"])
	_check(absf(rest - 0.5) < 0.08, "resting on the ground, not in it or over it (%.3f)" % (rest - 0.5))
	_check(b1["pos"].distance_to(b2["pos"]) >= 0.5 + 0.4 - 0.02, "and not inside each other")
	demo._edited(t.dig(b1["pos"] - Vector3.UP * 0.5, 2.0))
	var was_at: float = b1["pos"].y
	await _frames(180)
	_check(b1["pos"].y < was_at - 1.0, "a boulder falls into a hole dug under it (%.2f down)" % (was_at - b1["pos"].y))

	# Sand will not stand steep: a pit dug in it falls in to a slope it can hold.
	var sandy := Vector3(size0 * 0.5 + 20.0, 0.0, size0 * 0.5 + 34.0)
	sandy.y = demo._ground_at(sandy.x, sandy.z)
	demo._edited(t.paint(sandy, 7.0, 3))
	_check(t.material_under(sandy + Vector3.UP, 3.0) == 3 and demo.water_over(sandy) == 0.0, "a patch of dry ground is turned to sand")
	demo._edited(t.dig(sandy, 2.5))
	var steep_before := _steepest(t, sandy, 4.0)
	demo._disturb(sandy, 7.5)
	var slumped := 0
	while not demo.settling.is_empty() and slumped < 1800:
		await physics_frame
		slumped += 1
	var steep_after := _steepest(t, sandy, 4.0)
	_check(demo.settling.is_empty() and demo.slumps > 5, "the pit's sides fall in and come to rest (%.1f seconds, %d rounds)" % [slumped / 60.0, demo.slumps])
	_check(steep_before > 1.3 and steep_after < 0.85, "from a slope of %.2f to one sand can hold, %.2f" % [steep_before, steep_after])

	# Water: the body falls in with a splash, floats head out, and swims the way it looks.
	var pond := Vector3(demo.pond_at.x, demo.water_y + 3.0, demo.pond_at.z)
	var bed: float = demo._ground_at(pond.x, pond.z)
	var widest := 0.0
	var narrowest := 999.0
	for reach in demo.pond_shore:
		widest = maxf(widest, reach)
		narrowest = minf(narrowest, reach)
	_check(demo.water_y - bed > 1.4 and narrowest > 3.0 and widest < 59.0, "the pond is %.2f deep at its middle and from %.1f to %.1f across to its shore" % [demo.water_y - bed, narrowest, widest])
	_check(demo.water_over(Vector3(pond.x + widest + 6.0, bed, pond.z)) == 0.0 and demo.water_over(pond) == 0.0, "there is no water beyond the shore or above the surface")
	demo.pos = pond
	demo.vel = Vector3.ZERO
	demo.yaw = 0.0
	demo.pitch = 0.0
	await _frames(300)
	var out_of: float = demo._eye().y - demo.water_y
	_check(demo.swimming and not demo.on_ground, "dropped in the pond it swims")
	_check(out_of > 0.05 and out_of < 0.5 and absf(demo.vel.y) < 0.05, "and floats at rest with its eyes %.2f above the water" % out_of)
	var swam_from: Vector3 = demo.pos
	_key(KEY_W, true)
	await _frames(120)
	_key(KEY_W, false)
	_check(swam_from.distance_to(demo.pos) > 1.6 and swam_from.distance_to(demo.pos) < 2.8, "two seconds' swimming goes %.2f units" % swam_from.distance_to(demo.pos))
	demo.pos = Vector3(pond.x, bed + 0.1, pond.z)
	demo.pitch = -1.2
	await _frames(3)
	await process_frame
	await process_frame
	_check(demo.underwater and demo.env.fog_enabled, "with its eyes under, the water closes in")
	demo.pitch = 0.0
	await _frames(240)
	await process_frame
	_check(not demo.underwater and demo._eye().y > demo.water_y, "and left alone it comes back up")
	# Back onto dry land, where it started.
	demo.pos = Vector3(size0 * 0.5 - size0 * 0.2 - 9.0, 0.0, size0 * 0.5)
	demo.pos.y = demo._ground_at(demo.pos.x, demo.pos.z) + 0.2
	demo.vel = Vector3.ZERO
	await _frames(90)
	_check(demo.on_ground and not demo.swimming, "and walks again on dry land")

	# Night and day.
	demo.day = 0.5
	demo._set_day()
	var noon: float = demo.sun.light_energy
	demo.day_runs = false # the hours are this check's to set
	demo.day = 0.0
	demo.moon = 0.0
	demo._set_day()
	_check(noon > 1.0 and demo.sun.light_energy == 0.0 and not demo.sun.visible, "the sun is up at noon and gone at midnight")
	demo.moon = 0.5
	demo._set_day()
	_check(demo.by_moon and demo.sun.visible and demo.sun.light_energy > 0.05 and demo.sun.light_energy < noon * 0.25 and demo.moon_way.y > 0.5, "and a full moon lights the night, far fainter than the sun")
	# The hour and the moon come from the clock all share, and the weather with them.
	var hour: Vector2 = demo.terrain.hour(0.722, 0.0)
	_check(is_equal_approx(hour.x, 0.722) and is_equal_approx(demo.terrain.hour(0.0, 600.0).x, 0.5), "the clock gives the hour")
	var kinds_found := 0
	for kind in demo.WEATHER_KINDS.size():
		var when: float = demo.terrain.weather_when(7, 0.0, kind)
		if when >= 0.0:
			var w: Dictionary = demo.terrain.weather(7, when)
			kinds_found += int([w["cloud"] < 0.08, w["cloud"] > 0.9, w["rain"] > 0.5, w["storm"], w["fallout"] > 0.9, w["ether"] > 0.9, w["mist"] > 0.92, w["wind"] > 0.95 and w["rain"] == 0.0, w["rain"] > 0.5 and w["cold"] > 0.4 and w["cold"] < 0.6, w["rain"] > 0.5 and w["cold"] > 0.95][kind])
	_check(kinds_found == demo.WEATHER_KINDS.size(), "every kind of weather comes round, the strange ones too")
	demo.day = 0.35
	demo._set_day()

	# Digging under the feet.
	y0 = demo.pos.y
	var tris: int = demo.total_triangles
	demo._edited(t.dig(demo.pos, 2.5))
	_check(demo.total_triangles != tris, "a dig is meshed the moment it is made")
	await _frames(120)
	_check(demo.pos.y < y0 - 1.5 and demo.on_ground, "the body drops into a hole dug under it (%.2f down)" % (y0 - demo.pos.y))

	# Filling over the body.
	demo._edited(t.fill(demo.pos + Vector3.UP * 0.9, 2.0, 2))
	await _frames(180)
	var mid: float = t.distance(demo.pos + Vector3.UP * demo._height() * 0.5)
	_check(mid > 0.0, "ground filled in over it pushes it out (%.2f clear)" % mid)

	# The cave: find the chamber under the middle of the map and stand in it.
	var size: float = demo.ACROSS * t.chunk_size()
	var top: float = demo.UP_CHUNKS * t.chunk_size()
	var over := Vector3(size * 0.5 - size * 0.08, top - 1.0, size * 0.5 + size * 0.03)
	var surface: float = t.raycast(over, Vector3.DOWN, top)
	var y := over.y - surface - 2.0
	while y > 2.0 and t.distance(Vector3(over.x, y, over.z)) < 1.0:
		y -= 0.5
	_check(y > 2.0, "there is a chamber under the hill (%.1f below the grass)" % (over.y - surface - y))
	demo.pos = Vector3(over.x, y, over.z)
	demo.vel = Vector3.ZERO
	await _frames(180)
	_check(demo.on_ground, "the body stands on the cave's floor")
	var roof: float = t.raycast(demo._eye(), Vector3.UP, 30.0)
	_check(roof > 0.5 and roof < 14.0, "with a roof over its head (%.1f up)" % roof)
	await _frames(120)
	await process_frame
	_check(demo.shut > 0.7, "in here it is shut in (%.2f), so it echoes: reverb %.2f" % [demo.shut, demo.reverb.wet])
	_check(t.material_under(demo.pos + Vector3.UP * 0.3, 1.5) == 2, "and it stands on rock")
	demo.third_person = true
	demo.pitch = 0.3
	for turn in 8:
		demo.yaw = turn * PI / 4.0
		await _frames(2)
		await process_frame
		var clear: float = t.distance(demo.camera.position)
		if clear <= 0.0:
			_check(false, "the third-person camera is in the rock looking %d degrees round (%.2f)" % [turn * 45, clear])
	_check(true, "the third-person camera was tried all the way round")
	demo.third_person = false

	# Tunnelling on from the chamber: dig a way forward and walk into it.
	demo.yaw = 0.0
	demo.pitch = 0.0
	await _frames(2)
	var ahead: float = t.raycast(demo._eye(), demo._look(), 60.0)
	_check(ahead > 0.0, "the cave's wall is ahead (%.1f)" % ahead)
	var face: Vector3 = demo._eye() + demo._look() * ahead
	for i in 6:
		demo._edited(t.dig(face + demo._look() * (i * 1.5), 2.0))
	_check(t.distance(face + demo._look() * 4.0) > 0.5, "a tunnel dug on from it is open")

	# What is carried: the tunnel just dug is in the bag, and nothing is built of what is not.
	var bag: PackedFloat32Array = t.bag()
	_check(bag.size() == demo.MATERIALS.size() and bag[2] > 20.0, "the rock dug out is carried (%d of it)" % int(bag[2]))
	_check(demo.hud.bag.size() >= 2, "and shown: %d kinds in the bag" % demo.hud.bag.size())
	t.bag_add(1, -100000.0)
	var soil_gone: bool = t.bag()[1] == 0.0
	var before_fill: PackedFloat32Array = t.bag()
	t.fill(face, 1.0, 2)
	_check(soil_gone and t.bag()[2] < before_fill[2] - 1.0, "building with rock spends it (%d left of %d)" % [int(t.bag()[2]), int(before_fill[2])])
	# Clothes are come by: a thing made is theirs and goes on, a deed's due is given, and what is not theirs
	# is not worn whatever is asked for.
	var owned_before: int = t.owns()
	t.bag_add(4, 6.0)
	t.bag_add(9, 1.0) # wood carried: woodworking, which grinding a dye wants
	var coal_before: float = t.bag()[4]
	demo._knowing()
	var dye := TerrainFigure.OWNED.find(["dye", 10])
	demo._wear(dye)
	demo._knowing()
	_check(owned_before >> dye & 1 == 0 and t.owns() >> dye & 1 == 1 and t.bag()[4] == coal_before - 5.0, "a dye ground out of coal is theirs, and the coal spent")
	demo._wear(dye)
	demo._knowing()
	_check(TerrainFigure.unpack(demo.me_look)["top_dye"] == 10, "and their top is dyed with it")
	t.bag_add(8, 1.0)
	demo._knowing()
	var patch := TerrainFigure.OWNED.find(["patch", 1])
	_check(t.owns() >> patch & 1 == 1, "a diamond found is an eyepatch given")
	var asked := TerrainFigure.unpack(demo.me_look)
	asked["top"] = 7
	asked["cape"] = 2
	var worn := TerrainFigure.allowed(asked, t.owns())
	_check(worn["top"] == 1 and worn["cape"] == 0 and worn["top_dye"] == 10, "mail and a long cloak that are not theirs are not worn")
	_check(t.have(TerrainFigure.OWNED.find(["top", 4]), demo.pos) != "", "and nothing is bought with no trader by")
	t.bag_add(8, -1.0)
	# (The rule itself is tried in `terrain::craft`'s test: the square has no trader, so nothing in it is kept.)
	var stall: Vector4 = t.post()
	var at_stall := Vector3(stall.x, stall.y, stall.z)
	_check(t.kept(at_stall, 1.5) == (stall.w == 1.0) and not t.kept(at_stall + Vector3.DOWN * 6.0, 1.5) and not t.kept(at_stall + Vector3(12.0, 0.0, 0.0), 1.5), "only the trader's own ground is kept from digging")
	var seams := 0
	for c in demo.meshes.keys():
		for much in t.mesh(c).get("ores", PackedFloat32Array()):
			if much > 0.5:
				seams += 1
				break
	_check(seams >= 3, "ore shows at the surface somewhere: in %d chunks" % seams)

	# How the body is: a long fall hurts, it mends, and the compass reads the way faced.
	demo.yaw = -PI / 2.0
	await _frames(2)
	await process_frame
	_check(absf(wrapf(demo.hud.bearing - 90.0, -180.0, 180.0)) < 1.0, "facing east the compass says %d" % int(demo.hud.bearing))
	demo.health = 100.0
	demo.harm(30.0)
	_check(is_equal_approx(demo.health, 70.0) and demo.hurt > 0.5, "harm is felt (health %d)" % int(demo.health))
	demo.unhurt_for = 10.0
	await _frames(60)
	await process_frame
	_check(demo.health > 70.5, "and mends when left alone (%.1f)" % demo.health)
	demo.pos = Vector3(size0 * 0.5, top0 + 14.0, size0 * 0.62)
	demo.vel = Vector3.ZERO
	demo.health = 100.0
	guard = 0
	while guard < 600 and (guard < 30 or not demo.on_ground):
		await _frames(1)
		guard += 1
	_check(demo.health < 95.0, "a long fall hurts (landed at %.1f, health %d)" % [demo.fall_speed, int(demo.health)])
	demo.harm(1000.0)
	await _frames(150)
	for i in 150:
		await process_frame
	_check(demo.falls == 1 and demo.health > 99.0 and demo.pos.distance_to(demo.start_pos) < 6.0, "falling for good wakes them where they started (%.1f away)" % demo.pos.distance_to(demo.start_pos))

	print("%d failed" % fails)
	quit(fails)
