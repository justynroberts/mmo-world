extends SceneTree
## Makes what `scripts/face_from_photo.py` lays a photographed face out by: the head of the people in
## `models/people` seen square from the front (`head.png`), and every triangle of it that faces that way, each
## corner with where it is in that picture and where it is in the skin's picture (`head.json`).
##   godot --path godot --script res://tools/face_head.gd -- OUT_DIR
## With `woman` after it, the woman's head (for `--fit`: where her face's marks are). With `shapes` after it, instead a picture of the head in each shape a face can be chosen in (`shape_N.png`,
## N as `TerrainFigure.FACE_SHAPES`), for it to say which of them a photographed face is nearest.
const DOTS := 1024
const ACROSS := 0.36 # metres of head the picture is across

var skin_of: MeshInstance3D

func _initialize() -> void:
	var out: String = OS.get_cmdline_user_args()[0]
	root.size = Vector2i(DOTS, DOTS)
	var woman := OS.get_cmdline_user_args().size() > 1 and OS.get_cmdline_user_args()[1] == "woman"
	var shapes := OS.get_cmdline_user_args().size() > 1 and OS.get_cmdline_user_args()[1] == "shapes"
	var body: Node3D = load("res://models/people/%s.glb" % ("woman" if woman else "man")).instantiate()
	root.add_child(body)
	await process_frame
	var bones := body.find_child("Skeleton3D", true, false) as Skeleton3D
	var head := (bones.global_transform * bones.get_bone_global_rest(bones.find_bone("head"))).origin
	var middle := head + Vector3(0.0, 0.07, 0.0)
	var tris := PackedFloat32Array()
	for found: Node in body.find_children("*", "MeshInstance3D", true, false):
		var part := found as MeshInstance3D
		var what := String(part.name)
		if what != "body" and not what.begins_with("eyes__high-poly"):
			part.free()
			continue
		if what != "body":
			continue
		skin_of = part
		var m := ShaderMaterial.new()
		m.shader = load("res://scripts/person_skin.gdshader")
		m.set_shader_parameter("albedo_tex", load("res://models/people/skins/young_caucasian_%s.webp" % ("female" if woman else "male")))
		part.set_surface_override_material(0, m)
		var arrays := part.mesh.surface_get_arrays(0)
		var at: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var to := part.global_transform
		for k in range(0, index.size(), 3):
			var a := to * at[index[k]]
			var b := to * at[index[k + 1]]
			var c := to * at[index[k + 2]]
			if minf(a.y, minf(b.y, c.y)) < middle.y - ACROSS * 0.6 or absf(a.x - middle.x) > ACROSS * 0.6:
				continue
			if absf((b - a).cross(c - a).normalized().z) < 0.02:
				continue # edge on to the picture
			for corner in 3:
				var p: Vector3 = [a, b, c][corner]
				var t: Vector2 = uv[index[k + corner]]
				tris.append_array([(p.x - middle.x) / ACROSS + 0.5, (middle.y - p.y) / ACROSS + 0.5, p.z, t.x, t.y])
	var eye := Camera3D.new()
	eye.projection = Camera3D.PROJECTION_ORTHOGONAL
	eye.size = ACROSS
	eye.position = middle + Vector3(0.0, 0.0, 2.0)
	root.add_child(eye)
	for light: Array in [[Vector3(-20.0, 25.0, 0.0), 1.0], [Vector3(-10.0, -40.0, 0.0), 0.6]]:
		var sun := DirectionalLight3D.new()
		sun.rotation_degrees = light[0]
		sun.light_energy = light[1]
		root.add_child(sun)
	var air := WorldEnvironment.new()
	air.environment = Environment.new()
	air.environment.background_mode = Environment.BG_COLOR
	air.environment.background_color = Color(0.5, 0.5, 0.5)
	air.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	air.environment.ambient_light_color = Color.WHITE
	air.environment.ambient_light_energy = 0.6
	root.add_child(air)
	for i in 8:
		await process_frame
	# With `fit FILE.json OUT.png` after the folder: the head as that fit (a face's sidecar) makes it, to be
	# set beside the photograph it was made from (`face_from_photo.py --check`).
	if OS.get_cmdline_user_args().size() > 3 and OS.get_cmdline_user_args()[1] == "fit":
		var told: Variant = JSON.parse_string(FileAccess.get_file_as_string(OS.get_cmdline_user_args()[2]))
		for found: Node in body.find_children("*", "MeshInstance3D", true, false):
			var part := found as MeshInstance3D
			part.mesh = TerrainFigure.fitted(part.mesh, part.global_transform, head, false, PackedInt32Array(told["fit"]))
		for i in 6:
			await process_frame
		root.get_texture().get_image().save_png(OS.get_cmdline_user_args()[3])
		quit()
		return
	if shapes:
		for n in TerrainFigure.FACE_SHAPES.size():
			for k in skin_of.get_blend_shape_count():
				skin_of.set_blend_shape_value(k, 1.0 if String(skin_of.mesh.get_blend_shape_name(k)) == TerrainFigure.FACE_SHAPES[n] else 0.0)
			for i in 4:
				await process_frame
			root.get_texture().get_image().save_png(out.path_join("shape_%d.png" % n))
		print("SHAPES ", TerrainFigure.FACE_SHAPES.size())
		quit()
		return
	root.get_texture().get_image().save_png(out.path_join("head.png"))
	var f := FileAccess.open(out.path_join("head.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"across": ACROSS, "corners": Array(tris), "head": [head.x, head.y, head.z], "middle": [middle.x, middle.y, middle.z]}))
	f.close()
	print("HEAD ", tris.size() / 15, " triangles")
	quit()
