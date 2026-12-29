extends SceneTree
## One of several players in the country a `voxel-server --country` keeps, with nobody at the keys.
## scripts/check_country.sh starts the server and all of them and holds what they say against each other.
##   godot --path godot --script res://tools/check_country.gd -- --country --join HOST:PORT --role digger|watcher|late
## `digger` digs where it stands and fells the nearest tree; `watcher` stands by and must see both; `late` comes
## when it is done and must find both. Prints a line per check and, last, the hole and the trees down as it has them.
var fails := 0
var demo
var role := ""
var home := Vector3.ZERO

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	role = args[args.find("--role") + 1]
	_run.call_deferred()

func _check(ok: bool, what: String) -> void:
	print("%s %s: %s" % ["ok   " if ok else "FAIL ", role, what])
	if not ok:
		fails += 1

func _until(done: Callable, secs: float) -> bool:
	var till := Time.get_ticks_msec() + secs * 1000.0
	while not done.call():
		if Time.get_ticks_msec() > till or demo.net["stage"] == "lost":
			return false
		await physics_frame
	return true

func _wait(secs: float) -> void:
	await _until(func(): return false, secs)

func _far(to: Vector3) -> float:
	return Vector2(demo.pos.x - to.x, demo.pos.z - to.z).length()

func _face(to: Vector3) -> void:
	demo.yaw = atan2(demo.pos.x - to.x, demo.pos.z - to.z)

func _hole() -> int:
	# How much of the ground round where everybody starts is not as the land made it: a count of places a metre
	# apart, each weighted by how deep, so two who have the same ground say the same.
	var sum := 0
	for i in range(-12, 13):
		for j in range(-12, 13):
			var x := home.x + i
			var z := home.z + j
			var was: float = demo.terrain.land_height(x, z)
			var down: float = demo.terrain.raycast(Vector3(x, was + 6.0, z), Vector3.DOWN, 40.0)
			if down >= 0.0 and absf(down - 6.0) > 0.3:
				sum += roundi((down - 6.0) * 4.0)
	return sum

func _nearest_tree() -> Dictionary:
	var best := {}
	for c: Vector2i in demo.trees.columns:
		var one: Dictionary = demo.trees.columns[c]
		for i in one["ids"].size():
			var p: Vector4 = one["at"][i]
			var far := _far(Vector3(p.x, p.y, p.z))
			if not demo.trees.felled.has(one["ids"][i]) and (best.is_empty() or far < best["far"]):
				best = {"far": far, "id": one["ids"][i], "at": Vector3(p.x, p.y, p.z), "size": p.w, "kind": int(one["more"][i].y)}
	return best

func _run() -> void:
	demo = load("res://terrain_demo.tscn").instantiate()
	root.add_child(demo)
	demo.sound_on = false
	demo.help.visible = false
	demo.hands_off = true
	demo.held_keys = 0
	home = demo.terrain.country_start()
	_check(await _until(func(): return demo.net["stage"] == "playing", 240.0), "in the country")
	if demo.net["stage"] != "playing":
		print("INFO  %s: %s" % [role, demo.net.get("why", demo.net["stage"])])
		demo.queue_free()
		await process_frame
		quit(1)
		return
	await _wait(2.0)
	var under: float = demo.terrain.raycast(demo.pos + Vector3.UP, Vector3.DOWN, 6.0)
	_check(under >= 0.0 and under < 1.4 and _far(home) < 12.0, "stands on the ground where the country begins (%.1f over it, %.1f from the start)" % [under - 1.0, _far(home)])
	if role != "late":
		_check(await _until(func(): return not demo.people.is_empty(), 240.0), "somebody else is here")
	if role == "digger":
		await _wait(2.0)
		# The tree first: the hole is no place to set out from.
		var tree := _nearest_tree()
		if tree.is_empty() or tree["far"] > 150.0:
			print("INFO  digger: no tree within 150 units of the start")
		else:
			var there := await _until(func():
				_face(tree["at"])
				demo.held_keys = 1 | 64
				return _far(tree["at"]) < 1.5, 90.0)
			demo.held_keys = 0
			_check(there, "walks %.0f units to a tree" % tree["far"])
			var need: int = demo.trees.blows({"kind": tree["kind"], "size": tree["size"]})
			var down := await _until(func():
				_face(tree["at"])
				demo.pitch = atan2(tree["at"].y + 1.0 - demo._eye().y, maxf(_far(tree["at"]), 0.3))
				demo.held_keys = 128
				return demo.trees.felled.has(tree["id"]), need * 0.7 + 12.0)
			demo.held_keys = 0
			_check(down, "fells it in about %d blows" % need)
			await _wait(1.0)
			_check(demo.terrain.bag()[9] > 0.0, "and carries its wood (%d)" % int(demo.terrain.bag()[9]))
			# Wood in the bag is woodworking, and the server makes planks of it when asked.
			await _until(func(): return demo.terrain.kit()["known"][0]["known"], 5.0)
			_check(demo.terrain.kit()["known"][0]["known"], "and has learned woodworking by it")
			demo._make(0)
			await _until(func(): return demo.terrain.kit()["made"][0] > 0, 5.0)
			_check(demo.terrain.kit()["made"][0] == 4, "and makes planks of it (%d)" % demo.terrain.kit()["made"][0])
			await _until(func():
				_face(home)
				demo.held_keys = 1 | 64
				return _far(home) < 4.0, 90.0)
			demo.held_keys = 0
		_check(_far(home) < 6.0, "is back where the country begins")
		demo.pitch = -0.85
		demo.held_keys = 128
		await _wait(6.0)
		demo.held_keys = 0
		_check(_hole() != 0, "digs a hole")
	elif role == "watcher":
		_check(await _until(func(): return not demo.trees.felled.is_empty(), 240.0), "sees a tree come down")
		_check(await _until(func(): return _hole() != 0, 240.0), "sees the hole dug")
	else:
		_check(_hole() != 0, "finds the hole")
		_check(not demo.trees.felled.is_empty(), "finds a tree down")
	# Until the ground has been still for a while.
	var was := -1
	for i in 12:
		await _wait(3.0)
		var now := _hole()
		if now == was:
			break
		was = now
	_check(demo.net["stage"] == "playing", "still in the country")
	if demo.net["stage"] == "playing":
		print("INFO  %s: %d fps, %d ms there and back, put right %d times, %.3f at worst" % [role, Engine.get_frames_per_second(), demo.net["round_trip"] * 1000 / 60, demo.net["corrected"], demo.net["worst"]])
	var ids: Array = demo.trees.felled.keys()
	ids.sort()
	print("GROUND %s %d %s" % [role, _hole(), ids])
	demo.queue_free()
	await process_frame
	quit(fails)
