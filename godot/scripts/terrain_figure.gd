class_name TerrainFigure
extends Node3D
## A person as others see them: the mannequin of `models/people`, doing whatever fits how its body moves. It is
## told each frame where it is and what it is at (`pose`), and works the rest out: how fast its feet go, which
## clip, and the easing from one to the next.

const MODEL := "res://models/people/mannequin.glb"
const MOVES := "res://models/people/moves_1.res"
const ROUND := ["Idle", "Walk", "Jog_Fwd", "Sprint", "Crouch_Fwd", "Crouch_Idle", "Jump", "Swim_Fwd", "Swim_Idle"]
const TALL := 1.83          # the mannequin's own height, in metres
const BLEND := 0.22         # seconds from one clip into the next

# What each clip's feet cover in a second played as made, so they neither slide nor skate.
const STRIDE := {"Walk": 1.5, "Jog_Fwd": 3.6, "Sprint": 6.2, "Crouch_Fwd": 1.1, "Swim_Fwd": 1.4}

# Clips played once over the rest, and how much faster than made.
const DIG := "TreeChopping"   # a two-handed swing down at the ground
const FILL := "Farm_PlantSeed"
const THROW := "OverhandThrow"
const HASTE := {"TreeChopping": 1.5, "Farm_PlantSeed": 2.4, "OverhandThrow": 1.5}

var player: AnimationPlayer
var meshes: Array[MeshInstance3D] = []
var clip := ""
var busy_until := 0.0       # a clip played once (a blow, a landing) has the body until then
var clock := 0.0
var was_in_air := false
var coat: ShaderMaterial
var pick: Node3D            # in the right hand while it digs

# How the pick sits in the hand: turned and moved so, in the hand bone's own space.
const PICK_TURN := Vector3(90.0, 0.0, 0.0)
const PICK_AT := Vector3(0.0, 0.0, 0.0)

static var scene: PackedScene
static var dressed := {}    # the mannequin's meshes with where each vertex lies on the body written into its colour

# The mesh again, each vertex's colour saying where on the body it was made (the shader is handed vertices already
# moved by the bones, and cannot tell a sleeve from a boot without).
static func _dressed(mesh: Mesh) -> Mesh:
	if dressed.has(mesh):
		return dressed[mesh]
	var out := ArrayMesh.new()
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var at: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var where := PackedColorArray()
		where.resize(at.size())
		for i in at.size():
			where[i] = Color(clampf(at[i].y / 1.9, 0.0, 1.0), clampf(absf(at[i].x), 0.0, 1.0), clampf(at[i].z + 0.5, 0.0, 1.0))
		arrays[Mesh.ARRAY_COLOR] = where
		# One normal for every corner that shares a place: the body is made in pieces with hard edges between
		# them, and cloth pushed out along the pieces' own normals came apart at every joint.
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var shared := {}
		for i in at.size():
			var key := Vector3i((at[i] * 2000.0).round())
			shared[key] = shared.get(key, Vector3.ZERO) + normals[i]
		for i in at.size():
			normals[i] = (shared[Vector3i((at[i] * 2000.0).round())] as Vector3).normalized()
		arrays[Mesh.ARRAY_NORMAL] = normals
		var flags: int = mesh.surface_get_format(s) & (Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS)
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
	dressed[mesh] = out
	return out

func _init(height: float, tint: Color) -> void:
	if scene == null:
		scene = load(MODEL)
	var model := scene.instantiate() as Node3D
	model.scale = Vector3.ONE * (height / TALL)
	model.rotation.y = PI # made facing +z; a body here faces -z
	add_child(model)
	player = model.find_child("AnimationPlayer", true, false)
	# The body comes with the second library's clips; the first's (walking, running, swimming) were baked for it
	# by `tools/make_moves.gd`. Every figure shares the one library, so they are put in once.
	var clips := player.get_animation_library("")
	if not clips.has_animation("Walk"):
		var more: AnimationLibrary = load(MOVES)
		for name in more.get_animation_list():
			if not clips.has_animation(name):
				clips.add_animation(name, more.get_animation(name))
		for name in ROUND:
			clips.get_animation(name).loop_mode = Animation.LOOP_LINEAR
	# Its clothes in this person's colour, its joints darker.
	coat = ShaderMaterial.new()
	coat.shader = load("res://scripts/terrain_person.gdshader")
	coat.set_shader_parameter("tint", tint)
	# Nobody the same: skin and hair by the colour they were given.
	var own := absf(tint.r * 7.3 + tint.g * 13.7 + tint.b * 29.1)
	coat.set_shader_parameter("skin", Color(0.47, 0.37, 0.31).lerp(Color(0.24, 0.17, 0.13), fposmod(own * 3.0, 1.0) * 0.8))
	coat.set_shader_parameter("hair", [Color(0.09, 0.06, 0.04), Color(0.25, 0.14, 0.06), Color(0.03, 0.03, 0.03), Color(0.42, 0.30, 0.14), Color(0.35, 0.34, 0.33)][int(own * 11.0) % 5])
	for found: Node in model.find_children("*", "MeshInstance3D", true, false):
		var part := found as MeshInstance3D
		meshes.append(part)
		part.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		part.extra_cull_margin = 1.0 # the bones carry it out of the box it was made in
		part.mesh = _dressed(part.mesh)
		for s in part.mesh.get_surface_count():
			part.set_surface_override_material(s, coat)
	var hand := BoneAttachment3D.new()
	hand.bone_name = "hand_r"
	(model.find_child("Skeleton3D", true, false) as Skeleton3D).add_child(hand)
	pick = _make_pick()
	pick.position = PICK_AT
	pick.rotation_degrees = PICK_TURN
	pick.visible = false
	hand.add_child(pick)
	_play("Idle", 1.0)

const PICK_MODEL := "res://models/tools/pick/picke_dirty_01_1k.gltf"

## A pick made of plain shapes: an ash handle and a head of dark iron drawn out to a point either side.
static func _make_pick() -> Node3D:
	var all := Node3D.new()
	# A real one, scanned, if the project has it (`models/tools/README.md`); the plain shapes below if not.
	if ResourceLoader.exists(PICK_MODEL):
		var real: Node3D = (load(PICK_MODEL) as PackedScene).instantiate()
		real.scale = Vector3.ONE * 0.8
		real.position.y = 0.12 # held a hand's breadth from the butt
		all.add_child(real)
		return all
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.46, 0.33, 0.2)
	wood.roughness = 0.75
	var iron := StandardMaterial3D.new()
	iron.albedo_color = Color(0.16, 0.16, 0.17)
	iron.metallic = 0.85
	iron.roughness = 0.42
	var handle := MeshInstance3D.new()
	var shaft := CylinderMesh.new()
	shaft.top_radius = 0.017
	shaft.bottom_radius = 0.021
	shaft.height = 0.86
	shaft.radial_segments = 8
	shaft.rings = 0
	handle.mesh = shaft
	handle.material_override = wood
	handle.position.y = 0.31 # held a hand's breadth from the butt
	all.add_child(handle)
	for side in [-1.0, 1.0]:
		var half := MeshInstance3D.new()
		var spike := CylinderMesh.new()
		spike.top_radius = 0.004
		spike.bottom_radius = 0.03
		spike.height = 0.26
		spike.radial_segments = 6
		spike.rings = 0
		half.mesh = spike
		half.material_override = iron
		# Out to the side from the top of the handle, drooping a little toward the point.
		half.position = Vector3(side * 0.13, 0.715, 0.0)
		half.rotation_degrees.z = -side * 102.0
		all.add_child(half)
	var eye := MeshInstance3D.new()
	var block := BoxMesh.new()
	block.size = Vector3(0.07, 0.06, 0.06)
	eye.mesh = block
	eye.material_override = iron
	eye.position.y = 0.73
	all.add_child(eye)
	for part: MeshInstance3D in all.get_children():
		part.extra_cull_margin = 2.0
	return all

## Only its shadow: for the player's own body seen through their own eyes.
func shadow_only(yes: bool) -> void:
	for part in meshes:
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if yes else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	# Its pick too, or the owner sees it swing in front of them beside the one in their hand.
	for found: Node in pick.find_children("*", "MeshInstance3D", true, false):
		(found as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if yes else GeometryInstance3D.SHADOW_CASTING_SETTING_ON

## A thing done once over whatever else the body is at: a blow at the ground.
func act(what: String) -> void:
	if clock < busy_until - 0.12 and clip == what:
		return
	var rate := float(HASTE.get(what, 1.3))
	clip = ""
	pick.visible = what == DIG
	_play(what, rate)
	busy_until = clock + player.get_animation(what).length / rate * 0.85

## What the body is doing this frame: `speed` over the ground in metres a second, and how it stands.
func pose(delta: float, speed: float, crouching: bool, swimming: bool, in_air: bool, climbing: bool) -> void:
	clock += delta
	var landed := was_in_air and not in_air and not swimming
	was_in_air = in_air
	if landed and speed < 2.0:
		_play("Jump_Land", 1.3)
		busy_until = clock + 0.3
	if clock < busy_until and speed < 2.0 and not swimming and not in_air:
		return
	pick.visible = false
	if clip in HASTE:
		clip = "" # done: back to whatever the body is at
	var want := "Idle"
	if swimming:
		want = "Swim_Fwd" if speed > 0.4 else "Swim_Idle"
	elif climbing:
		want = "Swim_Fwd" # hand over hand up the face: the nearest the library has to it
	elif in_air:
		want = "Jump"
	elif crouching:
		want = "Crouch_Fwd" if speed > 0.25 else "Crouch_Idle"
	elif speed > 4.6:
		want = "Sprint"
	elif speed > 2.3:
		want = "Jog_Fwd"
	elif speed > 0.25:
		want = "Walk"
	var rate := 1.0
	if STRIDE.has(want) and not climbing:
		rate = clampf(speed / float(STRIDE[want]), 0.55, 1.7)
	_play(want, rate)

func _play(what: String, rate: float) -> void:
	if clip != what:
		clip = what
		player.play(what, BLEND)
	player.speed_scale = rate
