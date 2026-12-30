extends SceneTree
## Times the voxel demo on this machine's graphics card: as it starts, then with one thing at a time turned off,
## so what each costs is seen. Needs a window (not --headless); takes about a minute.
##   godot --path godot --resolution 1280x720 --script res://tools/bench_terrain.gd [-- --only plain]
## --only NAME times that one alone; --shot FILE saves a picture of the first.

const WARM := 25
const FRAMES := 40
var demo: Node3D
var a := {}

func _initialize() -> void:
	var u := OS.get_cmdline_user_args()
	for i in range(0, u.size() - 1, 2):
		a[u[i].trim_prefix("--")] = u[i + 1]
	create_timer(240.0).timeout.connect(func():
		print("BENCH gave up after 240 s")
		quit(1))
	_run.call_deferred()

func _time(label: String) -> void:
	if a.has("only") and a["only"] != label:
		return
	for i in WARM:
		await process_frame
	var vp := root.get_viewport_rid()
	var t0 := Time.get_ticks_usec()
	var gpu := 0.0
	var cpu := 0.0
	var script := 0.0
	var worst := 0.0
	var last := t0
	for i in FRAMES:
		await process_frame
		var now := Time.get_ticks_usec()
		worst = maxf(worst, (now - last) / 1000.0)
		last = now
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		cpu += RenderingServer.viewport_get_measured_render_time_cpu(vp)
		script += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	var ms := (Time.get_ticks_usec() - t0) / 1000.0 / FRAMES
	print("BENCH %-14s %5.1f fps  frame %5.1f ms (worst %5.1f)  gpu %5.1f  render cpu %4.1f  %5dk triangles %4d draws" % [label, 1000.0 / ms, ms, worst,
		gpu / FRAMES, cpu / FRAMES, Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1000, Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)])

## Running over open ground, where grass has to come and go: the hitches a still view does not show.
func _run_across() -> void:
	if a.has("only") and a["only"] != "running":
		return
	var home: Vector3 = demo.pos
	var frames: Array[float] = []
	var last := Time.get_ticks_usec()
	var t0 := last
	while last - t0 < 8000000:
		await process_frame
		var now := Time.get_ticks_usec()
		var dt := (now - last) / 1000000.0
		last = now
		frames.append(dt * 1000.0)
		demo.pos.z += 6.0 * dt
		demo.pos.y = demo._ground_at(demo.pos.x, demo.pos.z) + 0.05
	demo.pos = home
	frames.sort()
	print("BENCH %-14s %5.1f fps  half of frames under %.1f ms, 99%% under %.1f, worst %.1f, %d of %d over 33 ms" % ["running", frames.size() / 8.0,
		frames[frames.size() / 2], frames[int(frames.size() * 0.99)], frames[-1], frames.filter(func(f): return f > 33.0).size(), frames.size()])
	# The same again with nothing of the world drawn and the game's script stopped: what is left is the engine
	# and the machine. How far its slow frames stand from its usual one is how far this machine, as busy as it
	# is now, throws any frame; the game's own share of the spread above is what is over that.
	var spread := frames[int(frames.size() * 0.99)] - frames[frames.size() / 2]
	var quick := frames[frames.size() / 10]
	demo.visible = false
	demo.set_process(false)
	demo.set_physics_process(false)
	for i in 30:
		await process_frame
	var bare: Array[float] = []
	last = Time.get_ticks_usec()
	t0 = last
	while last - t0 < 4000000:
		await process_frame
		var now := Time.get_ticks_usec()
		bare.append((now - last) / 1000.0)
		last = now
	demo.visible = true
	demo.set_process(true)
	demo.set_physics_process(true)
	bare.sort()
	var bare_spread := bare[int(bare.size() * 0.99)] - bare[bare.size() / 2]
	print("BENCH %-14s half of frames under %.1f ms, 99%% under %.1f, worst %.1f: the machine by itself throws a frame %.1f ms late, the game running %.1f" % ["nothing drawn",
		bare[bare.size() / 2], bare[int(bare.size() * 0.99)], bare[-1], bare_spread, spread])
	print("BENCH %-14s the quickest tenth of the running frames took %.1f ms (%.0f fps): an estimate of what a machine left to the game would hold" % ["undisturbed", quick, 1000.0 / quick])

func _run() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	demo = load("res://terrain_demo.tscn").instantiate()
	demo.square_asked = not "--country" in OS.get_cmdline_user_args() # these are of the square unless told otherwise
	if demo.get_script() == null or not demo.get_script().can_instantiate():
		print("BENCH the demo's script does not load")
		quit(1)
		return
	root.add_child(demo)
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	demo.governed = a.has("governed") # --governed 1: with automatic resolution, as it is played
	# Everything meshed and the grass grown before the clock starts.
	var t0 := Time.get_ticks_msec()
	demo.set_physics_process(true)
	while not demo.queue.is_empty():
		demo._mesh_some(60.0)
		await process_frame
	print("BENCH meshed in %d ms" % (Time.get_ticks_msec() - t0))
	while not demo.coarse_due.is_empty() or not demo.jobs.is_empty():
		demo.grass_wait = 0.0
		await process_frame
	print("BENCH grass and coarser ground after %d ms" % (Time.get_ticks_msec() - t0))
	# And what grows on it, which goes on being set out for half a minute: timed before that, every number is
	# several milliseconds too high.
	while Time.get_ticks_msec() - t0 < 45000:
		await process_frame
	if demo.governed:
		for i in 2400: # long enough for it to find its level again after the world has come in
			await process_frame
	# What else the machine is doing decides half of what is read here: say so beside the numbers.
	var busy := []
	OS.execute("sysctl", ["-n", "vm.loadavg"], busy)
	print("BENCH machine load %s (over about 3 on this Mac, an empty scene drops frames by itself)" % ("".join(busy).strip_edges() if not busy.is_empty() else "unknown"))
	print("BENCH window %s, drawn at %s, scale %.2f, %dk ground triangles, %dk blades" % [DisplayServer.window_get_size(), Vector2(DisplayServer.window_get_size()) * root.scaling_3d_scale, root.scaling_3d_scale, demo.total_triangles / 1000, demo.blades / 1000])
	await _time("plain")
	if a.has("shot"):
		root.get_texture().get_image().save_png(a["shot"])
	await _run_across()
	var env: Environment = demo.env
	for prop in ["sdfgi_enabled", "ssil_enabled", "ssao_enabled", "volumetric_fog_enabled", "glow_enabled"]:
		var was = env.get(prop)
		env.set(prop, false)
		demo.mist_on = prop != "volumetric_fog_enabled" # the game puts the mist back itself otherwise
		await _time("no " + prop.trim_suffix("_enabled").left(10))
		env.set(prop, was)
		demo.mist_on = true
	demo.sun.shadow_enabled = false
	await _time("no shadow")
	demo.sun.shadow_enabled = true
	for g in demo.grass.values():
		g.visible = false
	await _time("no grass")
	for g in demo.grass.values():
		g.visible = true
	var flat := StandardMaterial3D.new()
	for m in demo.meshes.values():
		m.material_override = flat
	await _time("flat ground")
	for m in demo.meshes.values():
		m.material_override = demo.material
	var s := root.scaling_3d_scale
	root.scaling_3d_scale = 0.5
	await _time("half size")
	root.scaling_3d_scale = s
	for prop in ["sdfgi_enabled", "ssil_enabled", "ssao_enabled", "volumetric_fog_enabled", "glow_enabled"]:
		env.set(prop, false)
	demo.mist_on = false
	await _time("no effects")
	quit()
