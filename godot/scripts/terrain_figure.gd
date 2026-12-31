class_name TerrainFigure
extends Node3D
## A person as others see them: the mannequin of `models/people`, doing whatever fits how its body moves. It is
## told each frame where it is and what it is at (`pose`), and works the rest out: how fast its feet go, which
## clip, and the easing from one to the next.

const MODEL := "res://models/people/mannequin.glb"
const MOVES := "res://models/people/moves_1.res"
const BODIES := ["res://models/people/male.glb", "res://models/people/female.glb"]
# What is worn is put together from pieces, each made for the man and for the woman (`models/people/README.md`):
# two of each of top, sleeves, legs and feet, and five things over them. Which cloth each is cut from is in its
# name: a piece is drawn from its own cloth's picture in one of three weaves.
const TOPS := ["Peasant_Body", "Ranger_Body"]
const ARMS := ["Peasant_Arms", ""]            # long sleeves, or bare arms
const LEGS := ["Peasant_Legs", "Ranger_Legs"]
const FEET := ["Peasant_Feet", "Ranger_Feet_Boots"]
const OVER := {"hood": ["Ranger_Head_Hood", "Ranger_Head_Hood"], "pauldron": ["Ranger_Acc_Pauldron", "Ranger_Acc_Pauldrons"],
	"belts": ["Ranger_Body_Belts", "Ranger_Body_Belts"], "bracers": ["Ranger_Arms_Bracer", "Ranger_Arms_Bracer"],
	"kneepads": ["Ranger_Feet_KneePads", "Ranger_Feet_Kneepads"]}
const CLOTHS := ["res://models/people/T_Peasant_BaseColor.png", "res://models/people/T_Peasant_2_BaseColor.png", "res://models/people/T_Peasant_3_BaseColor.png",
	"res://models/people/T_Ranger_BaseColor.png", "res://models/people/T_Ranger_2_BaseColor.png", "res://models/people/T_Ranger_3_BaseColor.png"]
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
var skin_colour := Color.WHITE   # what their skin is tinted by, and the colour of their sleeve: the hand held
var sleeve_colour := Color.WHITE # in view through their own eyes is theirs
var pick: Node3D            # in the right hand while it digs

# How the pick sits in the hand: turned and moved so, in the hand bone's own space.
const PICK_TURN := Vector3(90.0, 0.0, 0.0)
const PICK_AT := Vector3(0.0, 0.0, 0.0)

static var scene: PackedScene
static var body_scenes: Array = []    # a man and a woman, and what each wears (`models/people/README.md`)
static var piece_scenes := {}         # each piece of clothing, once asked for
static var cloths: Array = []         # the cloth of each kind, in its three weaves

# What may be chosen of a look, and out of how many: `pack` puts them in the four bytes that travel
# (`voxel_net::msg::LOOK`) and `unpack` takes them out, so any four bytes are somebody. The body's two bits are
# the body and one more: none is no choice made, as the server says of one who sent none.
const CHOICES := {"body": 2, "top": 2, "arms": 2, "legs": 2, "feet": 2, "hood": 2, "pauldron": 2, "belts": 2,
	"bracers": 2, "kneepads": 2, "weave": 3, "hair": 3, "top_dye": 8, "legs_dye": 8, "skin": 8, "hair_dye": 8}
const DYES := [Color(1.0, 1.0, 1.0), Color(0.72, 0.86, 1.1), Color(1.1, 0.74, 0.62), Color(0.74, 1.0, 0.7), Color(1.08, 0.98, 0.66),
	Color(0.6, 0.58, 0.6), Color(0.88, 0.7, 0.8), Color(1.22, 1.18, 1.08)]
const SKINS := [Color(1.0, 1.0, 1.0), Color(0.95, 0.88, 0.82), Color(0.9, 0.8, 0.74), Color(0.84, 0.7, 0.6), Color(0.76, 0.62, 0.54),
	Color(0.66, 0.52, 0.45), Color(0.56, 0.43, 0.37), Color(0.42, 0.33, 0.29)]
const HAIRS := [Color(1.0, 1.0, 1.0), Color(1.35, 1.0, 0.72), Color(0.5, 0.5, 0.5), Color(1.9, 1.55, 1.0), Color(1.7, 1.7, 1.7),
	Color(1.45, 0.8, 0.52), Color(0.78, 0.62, 0.5), Color(1.15, 1.15, 1.22)]
const HAIR_NONE := 2 # (0 is cut short, 1 worn long)

static func pack(c: Dictionary) -> PackedByteArray:
	var b := PackedByteArray([0, 0, 0, 0])
	b[0] = (int(c["body"]) + 1) | int(c["hood"]) << 2 | int(c["pauldron"]) << 3 | int(c["belts"]) << 4 | int(c["bracers"]) << 5 | int(c["kneepads"]) << 6
	b[1] = int(c["top"]) | int(c["arms"]) << 1 | int(c["legs"]) << 2 | int(c["feet"]) << 3 | int(c["weave"]) << 4 | int(c["hair"]) << 6
	b[2] = int(c["top_dye"]) | int(c["legs_dye"]) << 3
	b[3] = int(c["skin"]) | int(c["hair_dye"]) << 3
	return b

static func unpack(b: PackedByteArray) -> Dictionary:
	return {"body": ((b[0] & 3) + 1) % 2, "hood": b[0] >> 2 & 1, "pauldron": b[0] >> 3 & 1, "belts": b[0] >> 4 & 1,
		"bracers": b[0] >> 5 & 1, "kneepads": b[0] >> 6 & 1, "top": b[1] & 1, "arms": b[1] >> 1 & 1, "legs": b[1] >> 2 & 1,
		"feet": b[1] >> 3 & 1, "weave": (b[1] >> 4 & 3) % 3, "hair": (b[1] >> 6 & 3) % 3, "top_dye": b[2] & 7, "legs_dye": b[2] >> 3 & 7,
		"skin": b[3] & 7, "hair_dye": b[3] >> 3 & 7}

## Somebody out of a number: for whoever chose nothing, and for a look taken at random.
static func anybody(from: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = from
	var c := {}
	for what: String in CHOICES:
		c[what] = rng.randi() % int(CHOICES[what])
	c["hair"] = c["body"] if rng.randf() < 0.75 else rng.randi() % 3 # mostly as their body comes
	for what: String in ["hood", "pauldron"]:
		c[what] = 1 if rng.randf() < 0.2 else 0
	return c

static func _piece(file: String) -> PackedScene:
	if not piece_scenes.has(file):
		piece_scenes[file] = load("res://models/people/%s.gltf" % file)
	return piece_scenes[file]

func _init(height: float, tint: Color, look := PackedByteArray()) -> void:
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
	# The mannequin is only the bones and the clips. On them goes a man or a woman (Quaternius' base characters, of
	# the same skeleton) and their clothes over them: the bones take their proportions, and their parts are
	# hung on them.
	if body_scenes.is_empty():
		for file in BODIES:
			body_scenes.append(load(file))
		for file in CLOTHS:
			cloths.append(load(file))
	var bones := model.find_child("Skeleton3D", true, false) as Skeleton3D
	for found: Node in model.find_children("*", "MeshInstance3D", true, false):
		found.queue_free()
	# Nobody the same: as they chose (`look`), or with no choice made, somebody out of the colour they were given.
	var c := anybody(int(absf(tint.r * 7.3 + tint.g * 13.7 + tint.b * 29.1) * 100003.0))
	if look.size() >= 4 and look[0] & 3 > 0:
		c = unpack(look)
	var which: int = c["body"]
	var sex: String = ["Male_", "Female_"][which]
	skin_colour = SKINS[c["skin"]]
	var hair: Color = HAIRS[c["hair_dye"]]
	var top_dye: Color = DYES[c["top_dye"]]
	var legs_dye: Color = DYES[c["legs_dye"]]
	sleeve_colour = skin_colour * Color(0.86, 0.62, 0.5) if c["arms"] == 1 else Color(0.36, 0.34, 0.27) * top_dye
	# The body first (the bones take its proportions), its hair as chosen, then each piece worn with its dye.
	var wear: Array = [[body_scenes[which], Color.WHITE]]
	var borrowed := false
	if c["hair"] != which and c["hair"] != HAIR_NONE and c["hood"] == 0:
		wear.append([body_scenes[c["hair"]], Color.WHITE])
		borrowed = true
	wear.append([_piece(sex + TOPS[c["top"]]), top_dye])
	if ARMS[c["arms"]] != "":
		wear.append([_piece(sex + ARMS[c["arms"]]), top_dye])
	wear.append([_piece(sex + LEGS[c["legs"]]), legs_dye])
	wear.append([_piece(sex + FEET[c["feet"]]), Color.WHITE])
	for what: String in OVER:
		if c[what] == 1:
			wear.append([_piece(sex + OVER[what][which]), top_dye if what == "hood" else Color.WHITE])
	for k in wear.size():
		var made := (wear[k][0] as PackedScene).instantiate() as Node3D
		var dye: Color = wear[k][1]
		if k == 0:
			var his := made.find_child("Skeleton3D", true, false) as Skeleton3D
			for b in bones.get_bone_count():
				var same := his.find_bone(bones.get_bone_name(b))
				if same >= 0:
					bones.set_bone_rest(b, his.get_bone_rest(same))
			bones.reset_bone_poses()
		for found: Node in made.find_children("*", "MeshInstance3D", true, false):
			var part := found as MeshInstance3D
			var is_hair := String(part.name).contains("_Hair_")
			# Of the body, its own hair only if that is the hair chosen and no hood is over it; of the other
			# body, brought for its hair, nothing else.
			if k == 0 and is_hair and (c["hair"] != which or c["hood"] == 1):
				continue
			if k == 1 and borrowed and not is_hair:
				continue
			part.get_parent().remove_child(part)
			part.owner = null
			bones.add_child(part)
			part.skeleton = NodePath("..")
			part.transform = Transform3D.IDENTITY
			meshes.append(part)
			part.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
			part.extra_cull_margin = 1.0 # the bones carry it out of the box it was made in
			for m in part.mesh.get_surface_count():
				var as_made := part.mesh.surface_get_material(m) as BaseMaterial3D
				if as_made == null:
					continue
				var mine := as_made.duplicate() as BaseMaterial3D
				var what := String(as_made.resource_name)
				if what.contains("Peasant") or what.contains("Ranger"):
					# (Her hose in the paler weaves is the colour of skin, and reads as none: it has the first.)
					var weave: int = 0 if String(part.name).contains("Female_Peasant_Legs") else c["weave"]
					mine.albedo_texture = cloths[(3 if what.contains("Ranger") else 0) + weave]
					mine.albedo_color = dye
				elif what.contains("Hair"):
					mine.albedo_color = hair
				elif what.contains("Human"):
					mine.albedo_color = skin_colour
				part.set_surface_override_material(m, mine)
		made.free()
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
