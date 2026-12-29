extends SceneTree
# Stands the trees in a row to look at: every shape of each kind, then each kind as it is drawn far off, then
# the stumps.   godot --path godot --script res://tools/tree_lineup.gd -- --out FILE.png [--far]

func _initialize() -> void:
	go.call_deferred()

func go() -> void:
	var args := OS.get_cmdline_user_args()
	var out: String = args[args.find("--out") + 1]
	var world := Node3D.new()
	root.add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, 35, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	world.add_child(sun)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_SKY
	env.environment.sky = Sky.new()
	env.environment.sky.sky_material = ProceduralSkyMaterial.new()
	env.environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	world.add_child(env)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(300, 300)
	ground.mesh = plane
	var earth := StandardMaterial3D.new()
	earth.albedo_color = Color(0.2, 0.26, 0.1)
	ground.material_override = earth
	world.add_child(ground)
	var trees := TerrainTrees.new()
	world.add_child(trees)
	var x := 0.0
	var row := []
	for kind in 2:
		row.append_array(trees.whole[kind])
	row.append_array(trees.plain)
	row.append_array(trees.stumps)
	for mesh: Mesh in row:
		var m := MeshInstance3D.new()
		m.mesh = mesh
		m.position = Vector3(x, 0, 0)
		world.add_child(m)
		var faces := 0
		for s in mesh.get_surface_count():
			faces += mesh.surface_get_array_index_len(s) / 3
		print("at ", x, ": ", faces, " triangles")
		x += 11.0
	var cam := Camera3D.new()
	world.add_child(cam)
	var far := "--far" in args
	cam.fov = 40.0
	cam.look_at_from_position(Vector3(x * 0.5 - 5.0, 7.0 if not far else 12.0, 62.0 if not far else 150.0), Vector3(x * 0.5 - 5.0, 6.0, 0.0))
	if "--at" in args:
		var at := float(args[args.find("--at") + 1])
		cam.fov = 55.0
		cam.look_at_from_position(Vector3(at + 4.0, 2.0, 15.0), Vector3(at, 6.5, 0.0))
	cam.current = true
	for i in 30:
		await process_frame
	root.get_texture().get_image().save_png(out)
	quit()
