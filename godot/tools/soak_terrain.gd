extends SceneTree
## The bake-in: the voxel demo played by nobody for minutes on end, to find what a short run does not: frames
## that get slower, memory that creeps up, things left behind. It runs across the ground and through the cave
## turning as it goes, digs, heaps sand, smooths and flattens (all of which mesh, grow grass and slump), throws
## boulders, and takes the day round to night and back and the weather through clear, overcast, rain and storm. Every half minute it says how the frames were and what
## is held; at the end it fails on frames that got worse, memory or objects that kept growing, or too many slow
## frames. Needs a window (the graphics card is what is being tried); the mouse is left alone.
##   godot --path godot --resolution 1280x720 --script res://tools/soak_terrain.gd -- [--secs 300] [--governed 1]
## Exits with the number of things that failed.

const EVERY := 30.0
var demo: Node3D
var a := {}
var rows: Array[Dictionary] = []

func _initialize() -> void:
	var u := OS.get_cmdline_user_args()
	for i in range(0, u.size() - 1, 2):
		a[u[i].trim_prefix("--")] = u[i + 1]
	_run.call_deferred()

func _key(code: Key, down: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = down
	Input.parse_input_event(ev)

func _held() -> Dictionary:
	return {
		"memory": Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
		"video": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
		"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"orphans": int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
	}

func _run() -> void:
	var secs := float(a.get("secs", "300"))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	demo = load("res://terrain_demo.tscn").instantiate()
	demo.square_asked = not "--country" in OS.get_cmdline_user_args() # these are of the square unless told otherwise
	if demo.get_script() == null or not demo.get_script().can_instantiate():
		print("SOAK the demo's script does not load")
		quit(1)
		return
	root.add_child(demo)
	demo.always_active = true
	demo.sound_on = false
	demo.governed = a.has("governed")
	while not demo.queue.is_empty():
		demo._mesh_some(60.0)
		await process_frame
	for i in 240:
		await process_frame
	var t = demo.terrain
	var size: float = demo.ACROSS * t.chunk_size()
	var dice := RandomNumberGenerator.new()
	dice.seed = 20261227
	var frames: Array[float] = []
	var began := Time.get_ticks_usec()
	var last := began
	var window_from := began
	var turn_at := 0.0
	var act_at := 2.0
	var weather_at := 10.0
	var want_yaw: float = demo.yaw
	var edits := 0
	var thrown := 0
	var slow_all := 0
	var frames_all := 0
	var day0: float = demo.day
	var blame := {} # for the slow frames of a window: what the time went on, in ms
	var did := ""
	var did_ms := 0.0
	_key(KEY_W, true)
	_key(KEY_SHIFT, true)
	while true:
		await process_frame
		var now := Time.get_ticks_usec()
		var dt := (now - last) / 1000000.0
		last = now
		var at := (now - began) / 1000000.0
		frames.append(dt * 1000.0)
		if dt > 0.0334:
			# What this slow frame was made of: the tool used in it, the game's own two loops, and the rest (drawing).
			var process := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
			var physics := Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
			blame["drawing and the rest"] = blame.get("drawing and the rest", 0.0) + maxf(0.0, dt * 1000.0 - process - physics)
			if did != "":
				blame[did] = blame.get(did, 0.0) + did_ms
			for part in demo.spent:
				blame[part] = blame.get(part, 0.0) + demo.spent[part] / 1000.0
		demo.spent.clear()
		did = ""
		did_ms = 0.0
		# Round the ground, turning back in from its edges, in and out of the cave as it comes.
		if at >= turn_at:
			turn_at = at + dice.randf_range(1.5, 6.0)
			var middle := Vector3(size * 0.5, 0.0, size * 0.5)
			var out: Vector3 = demo.pos - middle
			out.y = 0.0
			if out.length() > size * 0.33 or dice.randf() < 0.25:
				var to: Vector3 = middle + Vector3(dice.randf_range(-40.0, 40.0), 0.0, dice.randf_range(-40.0, 40.0)) - demo.pos
				want_yaw = atan2(-to.x, -to.z)
			else:
				want_yaw += dice.randf_range(-1.6, 1.6)
			if dice.randf() < 0.3:
				_key(KEY_SPACE, true)
		elif at > turn_at - 1.0:
			_key(KEY_SPACE, false)
		demo.yaw = lerp_angle(demo.yaw, want_yaw, minf(1.0, dt * 2.5))
		demo.pitch = -0.25 + 0.2 * sin(at * 0.4)
		# The day goes round once in the run, so every light and the night are passed through.
		demo.day = fposmod(day0 + at / secs, 1.0)
		demo._set_day()
		# And the weather through all its kinds, a third of a minute each: clear, overcast, rain, storm.
		if at >= weather_at:
			weather_at = at + 20.0
			demo.weather_next()
		# Something done to the ground or thrown, a few times a second at its busiest.
		if at >= act_at:
			act_at = at + dice.randf_range(0.15, 1.2)
			var from: Vector3 = demo._eye()
			var dir: Vector3 = demo._look()
			var far: float = t.raycast(from, dir, 12.0)
			var hit: Vector3 = from + dir * (far if far >= 0.0 else 6.0)
			var r := dice.randf_range(0.8, 3.0)
			var t0 := Time.get_ticks_usec()
			var what := dice.randi() % 7
			did = ["dig", "dig", "heap sand", "fill above", "smooth", "flatten", "boulder"][what]
			match what:
				0, 1:
					demo._edited(t.dig(hit, r))
					demo._disturb(hit, r + 5.0)
				2:
					var into := hit - dir * r * 0.4
					if into.distance_to(demo.pos + Vector3.UP) > r + 1.0:
						demo._edited(t.fill(into, r, 3))
						demo._disturb(into, r + 5.0)
				3:
					demo._edited(t.fill(hit + Vector3.UP * (r + 1.5), r * 0.7, dice.randi() % 4))
					demo._disturb(hit, r + 5.0)
				4:
					demo._edited(t.smooth(hit, r * 1.5, 0.8))
				5:
					demo._edited(t.flatten(Vector3(hit.x, demo.pos.y, hit.z), r * 1.6, dice.randi() % 4, 0.6))
				6:
					demo.throw_boulder(from + dir * 1.2, dir * dice.randf_range(4.0, 11.0) + Vector3.UP * 2.0, dice.randf_range(0.25, 0.7))
					thrown += 1
			did_ms = (Time.get_ticks_usec() - t0) / 1000.0
			edits += 1
		if (now - window_from) / 1000000.0 >= EVERY or at >= secs:
			frames.sort()
			var n := frames.size()
			var slow := frames.filter(func(f: float) -> bool: return f > 33.4).size()
			slow_all += slow
			frames_all += n
			var row := _held()
			row["median"] = frames[n / 2]
			row["p99"] = frames[int(n * 0.99)]
			row["worst"] = frames[-1]
			rows.append(row)
			print("SOAK %4d s  %5.1f fps  half under %4.1f ms  99%% under %5.1f  worst %5.1f  %2d slow | %4.0f MB  video %4.0f MB  %6d objects  %5d nodes  %d orphans | %d chunks  %d grass  %d plants  %d jobs  %d to mesh  %d boulders  scale %.2f  %s, %d%% wet, %d strokes" % [
				int(at), n / ((now - window_from) / 1000000.0), row["median"], row["p99"], row["worst"], slow, row["memory"], row["video"], row["objects"], row["nodes"], row["orphans"],
				demo.meshes.size(), demo.grass.size(), demo.plants.size(), demo.jobs.size(), demo.queue.size(), demo.boulders.size(), demo.gov_scale, demo.weather_words(), int(demo.wetness * 100.0), demo.strikes_seen])
			if not blame.is_empty():
				var said := []
				var by := blame.keys()
				by.sort_custom(func(x: String, y: String) -> bool: return blame[x] > blame[y])
				for k in by:
					if blame[k] >= 20.0:
						said.append("%s %d ms" % [k, blame[k]])
				print("SOAK        slow frames went on: " + ", ".join(said))
			blame.clear()
			frames.clear()
			window_from = now
		if at >= secs:
			break
	_key(KEY_W, false)
	_key(KEY_SHIFT, false)
	_key(KEY_SPACE, false)
	# The verdict: the second window against the last, the first being still settling in.
	var fails := 0
	var early: Dictionary = rows[mini(1, rows.size() - 1)]
	var late: Dictionary = rows[-1]
	var checks := [
		# Governed, the game spends what time it has on sharpness, so the frames are held to the governor's own aim.
		[late["median"] <= (19.0 if demo.governed else early["median"] * 1.25 + 1.0), "frames no slower at the end (%.1f ms then, %.1f now)" % [early["median"], late["median"]]],
		[late["memory"] <= early["memory"] * 1.25 + 40.0, "memory not creeping (%.0f MB then, %.0f now)" % [early["memory"], late["memory"]]],
		[late["video"] <= early["video"] * 1.25 + 60.0, "the card's memory not creeping (%.0f MB then, %.0f now)" % [early["video"], late["video"]]],
		[late["nodes"] <= early["nodes"] * 1.3 + 200, "nodes not piling up (%d then, %d now)" % [early["nodes"], late["nodes"]]],
		[late["orphans"] <= early["orphans"] + 20, "nothing left orphaned (%d then, %d now)" % [early["orphans"], late["orphans"]]],
		[slow_all <= frames_all / 100, "under 1 frame in 100 slower than 33 ms (%d of %d)" % [slow_all, frames_all]],
	]
	for c in checks:
		print(("ok    " if c[0] else "FAIL  ") + String(c[1]))
		if not c[0]:
			fails += 1
	print("SOAK done: %d s, %d things done to the ground, %d boulders thrown, %d failed" % [int(secs), edits, thrown, fails])
	quit(fails)
