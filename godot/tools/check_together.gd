extends SceneTree
## One of several players in a world a voxel-server keeps, with nobody at the keys. scripts/check_together.sh starts
## the server and all of them and holds what they say against each other.
##   godot --path godot --script res://tools/check_together.gd -- --join HOST:PORT --role lead|follow|late [--shots DIR]
## `lead` walks into the cave and digs; `follow` comes after, watches and digs too; `late` comes when it is done.
## Prints a line per check and, last, what the ground adds up to.
var fails := 0
var demo
var role := ""
var shots := ""

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	role = args[args.find("--role") + 1]
	if args.has("--shots"):
		shots = args[args.find("--shots") + 1]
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

func _go(to: Vector3, near: float, keys: int) -> bool:
	var there := await _until(func():
		_face(to)
		demo.held_keys = keys | 2048
		return _far(to) < near, 40.0)
	demo.held_keys = 2048
	return there

func _shot(name: String) -> void:
	if shots != "":
		await process_frame
		await process_frame
		root.get_texture().get_image().save_jpg("%s/%s_%s.jpg" % [shots, role, name], 0.9)

func _look_at_other() -> void:
	if _other() == null:
		return
	_face(_other().position)
	demo.pitch = atan2(_other().position.y + 1.2 - demo._eye().y, _far(_other().position))

func _other() -> Node3D:
	return demo.people.values()[0] if not demo.people.is_empty() else null

func _run() -> void:
	demo = load("res://terrain_demo.tscn").instantiate()
	demo.square_asked = not "--country" in OS.get_cmdline_user_args() # these are of the square unless told otherwise
	root.add_child(demo)
	demo.sound_on = false
	demo.help.visible = false
	demo.held_keys = 2048
	var size: float = demo.ACROSS * demo.terrain.chunk_size()
	var mouth := Vector3(size * 0.3, 0.0, size * 0.5)
	var chamber := Vector3(size * 0.42, 0.0, size * 0.53)
	_check(await _until(func(): return demo.net["stage"] == "playing", 120.0), "in the world")
	if role != "late":
		_check(await _until(func(): return _other() != null, 180.0), "somebody else is here")
		if _other() == null:
			demo.queue_free()
			await process_frame
			quit(1)
			return
	if role == "lead":
		await _wait(3.0)
		_check(await _go(mouth, 1.5, 1), "walks to the cave")
		_check(await _go(chamber, 1.0, 1), "and into its chamber")
		var roof: float = demo.terrain.raycast(demo._eye(), Vector3.UP, 20.0)
		_check(roof > 0.0, "with a roof over it (%.1f up)" % roof)
		_check(await _until(func(): return _other() != null and _other().position.distance_to(demo.pos) < 9.0, 30.0), "and the other comes in after")
		# Not a stroke until the other has stopped beside us and had a look: on a slow machine they were still
		# on the way in when the digging was over, and never saw it.
		await _until(func(): return _other() != null and _other().position.distance_to(demo.pos) < 6.0, 30.0)
		await _wait(3.0)
		demo.yaw += PI * 0.5
		var t := Time.get_ticks_msec()
		await _until(func():
			demo.pitch = -0.4 + sin((Time.get_ticks_msec() - t) * 0.004) * 0.5
			demo.held_keys = 2048 | 128 | 1
			return false, 9.0)
		demo.held_keys = 2048
		await _wait(5.0)
	elif role == "follow":
		await _until(func():
			_face(_other().position)
			return _far(_other().position) > 5.0, 20.0)
		await _shot("outside")
		_check(await _go(mouth, 1.5, 1), "walks to the cave")
		_check(await _go(chamber, 4.5, 1), "and in after the other")
		_check(await _until(func(): return demo.terrain.raycast(_other().position + Vector3.UP * 1.6, Vector3.UP, 20.0) > 0.0, 20.0), "sees them under the roof")
		_look_at_other()
		await _wait(1.0)
		await _shot("inside")
		var tris: int = demo.total_triangles
		_check(await _until(func(): return demo.total_triangles != tris, 20.0), "sees the ground change as they dig")
		await _wait(4.0)
		_look_at_other()
		await _wait(0.5)
		await _shot("dug")
		# And digs too, down into the floor.
		demo.pitch = -0.8
		demo.held_keys = 2048 | 128
		await _wait(1.5)
		demo.held_keys = 2048
	# Until the ground has been still for a while everywhere.
	var was := ""
	for i in 12:
		await _wait(3.0)
		var now: String = demo.terrain.digest()
		if now == was:
			break
		was = now
	if role != "lead" or demo.net["stage"] == "playing":
		_check(demo.net["stage"] == "playing", "still in the world")
	if demo.net["stage"] == "playing":
		print("INFO  %s: %d fps, %d ms there and back, put right %d times, %.3f at worst" % [role, Engine.get_frames_per_second(), demo.net["round_trip"] * 1000 / 60, demo.net["corrected"], demo.net["worst"]])
	print("GROUND %s %s" % [role, demo.terrain.digest()])
	demo.queue_free()
	await process_frame
	quit(fails)
