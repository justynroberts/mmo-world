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

# What may be chosen of a look, and out of how many. `pack` writes them as one number, a digit each of its
# own size, in the eight bytes that travel (`voxel_net::msg::LOOK`), and `unpack` takes them out, so any eight
# bytes are somebody; all nought is no choice made, as the server says of one who sent none. (All the choices
# multiplied are a few thousand million million, of the nine million million million eight bytes hold.)
const CHOICES := {"body": 2, "top": 2, "arms": 2, "legs": 2, "feet": 2, "head": 5, "pauldron": 2, "belts": 2,
	"bracers": 2, "kneepads": 2, "pack": 2, "scarf": 2, "weave": 3, "legs_weave": 3, "hair": 7, "top_dye": 12, "arms_dye": 12,
	"legs_dye": 12, "leather": 5, "skin": 8, "hair_dye": 10, "height": 5, "build": 5, "face": 5, "eyes": 7, "marks": 9}
# (Dyes multiply the cloth's own colour, which is pale or drab, so a bright one is well over 1 in what it keeps:
# undyed, woad blue, madder red, green, weld yellow, black, purple, bleached, orange, teal, rose, walnut.)
const DYES := [Color(1.0, 1.0, 1.0), Color(0.42, 0.72, 1.55), Color(1.45, 0.42, 0.36), Color(0.5, 1.25, 0.45), Color(1.55, 1.2, 0.34),
	Color(0.4, 0.39, 0.42), Color(0.95, 0.5, 1.2), Color(1.4, 1.36, 1.28), Color(1.6, 0.8, 0.3), Color(0.38, 1.05, 1.0),
	Color(1.5, 0.72, 0.9), Color(0.8, 0.58, 0.42)]
# Leather (boots, belts, bracers, the pack): as made, dark, black, red, pale.
const LEATHERS := [Color(1.0, 1.0, 1.0), Color(0.6, 0.52, 0.46), Color(0.32, 0.31, 0.32), Color(1.25, 0.62, 0.48), Color(1.3, 1.22, 1.05)]
const SKINS := [Color(1.0, 1.0, 1.0), Color(0.95, 0.88, 0.82), Color(0.9, 0.8, 0.74), Color(0.84, 0.7, 0.6), Color(0.76, 0.62, 0.54),
	Color(0.66, 0.52, 0.45), Color(0.56, 0.43, 0.37), Color(0.42, 0.33, 0.29)]
const HAIRS := [Color(1.0, 1.0, 1.0), Color(1.35, 1.0, 0.72), Color(0.5, 0.5, 0.5), Color(1.9, 1.55, 1.0), Color(1.7, 1.7, 1.7),
	Color(1.45, 0.8, 0.52), Color(1.15, 1.15, 1.22), Color(2.3, 2.05, 1.5), Color(1.0, 0.52, 0.4), Color(0.76, 0.62, 0.5)]
# Hair: which cut (0 short, 1 long, 2 none) and what is added to it, in the order chosen: cut short, worn
# long, none, a knot on top, a bun behind, a tail down the back, worn long with a knot.
const HAIR_CUTS := [[0, ""], [1, ""], [2, ""], [0, "knot"], [0, "bun"], [0, "tail"], [1, "knot"]]
const HAIR_NONE := 2
# What is on the head: nothing, a hood, a felt hat, a straw hat, a close cap.
const HEAD_HOOD := 1
const HEAD_FELT := 2
const HEAD_STRAW := 3
const HEAD_CAP := 4
# How tall (of the height they are made to), how they are built (across, and the chest and arms on their own),
# the shape of the head (across, up, deep), and the colour of the eye (none: brown, as painted).
const HEIGHTS := [0.92, 0.96, 1.0, 1.04, 1.08]
const BUILDS := [[0.9, 0.95], [0.95, 0.98], [1.0, 1.0], [1.06, 1.03], [1.12, 1.07]]
const FACES := [Vector3(1.0, 1.0, 1.0), Vector3(0.95, 1.05, 0.98), Vector3(1.06, 0.97, 1.02), Vector3(0.94, 0.94, 0.94), Vector3(1.06, 1.06, 1.06)]
const EYES := [Color(0, 0, 0, 0), Color(0.42, 0.6, 0.86), Color(0.44, 0.68, 0.42), Color(0.62, 0.68, 0.72), Color(0.62, 0.5, 0.22),
	Color(0.2, 0.14, 0.1), Color(0.9, 0.62, 0.18)]
# What is on the face: nothing, freckles, stubble, a beard, a moustache, a band of woad across the eyes, stripes
# of ochre on the cheeks, a scar, kohl round the eyes. Where a face is in its skin's picture, by body: the middle
# across, the eyes' and the mouth's height, and half the eyes' spacing (all as parts of the picture).
const MARKS_HAIRY := [2, 3, 4]
const FACE_AT := [[0.171, 0.167, 0.263, 0.060], [0.157, 0.133, 0.211, 0.051]]

static func pack(c: Dictionary) -> PackedByteArray:
	var n := 0
	for what: String in CHOICES:
		n = n * int(CHOICES[what]) + int(c.get(what, 0)) % int(CHOICES[what])
	var b := PackedByteArray([0, 0, 0, 0, 0, 0, 0, 0])
	b.encode_s64(0, n + 1)
	return b

static func unpack(b: PackedByteArray) -> Dictionary:
	var n: int = absi(b.decode_s64(0)) - 1
	var c := {}
	var order := CHOICES.keys()
	for k in range(order.size() - 1, -1, -1):
		var many := int(CHOICES[order[k]])
		c[order[k]] = n % many
		n /= many
	return c

static var mark_pictures := {}

## What is on a face, as a picture to lay over the skin's and darken it by (a picture the size of the skin's, clear
## but for the face): made once for each body and mark, and for those that are hair, each colour of hair.
static func _marks(body: int, which: int, hair: Color) -> Texture2D:
	var hairy := which in MARKS_HAIRY
	var key := "%d %d %s" % [body, which, hair if hairy else Color.WHITE]
	if mark_pictures.has(key):
		return mark_pictures[key]
	const W := 512
	var picture := Image.create(W, W, false, Image.FORMAT_RGBA8)
	picture.fill(Color(1, 1, 1, 0))
	var at: Array = FACE_AT[body]
	var across: float = at[3]
	var down: float = float(at[2]) - float(at[1])
	var ink := (Color(0.3, 0.23, 0.19) * hair).clamp()
	if which == 1:
		var rng := RandomNumberGenerator.new()
		rng.seed = 77
		for k in 90:
			var u := rng.randf_range(-1.7, 1.7)
			var v := rng.randf_range(0.12, 0.62) - 0.1 * absf(u)
			var spot := Color(0.66, 0.44, 0.34, rng.randf_range(0.4, 0.85))
			var px := int((float(at[0]) + u * across) * W)
			var py := int((float(at[1]) + v * down) * W)
			picture.set_pixel(px, py, spot)
			picture.set_pixel(px + 1, py, spot)
	else:
		for y in range(int((at[1] - 0.9 * down) * W), int((at[1] + 2.3 * down) * W)):
			for x in range(int((at[0] - 2.7 * across) * W), int((at[0] + 2.7 * across) * W)):
				var u: float = ((x + 0.5) / W - float(at[0])) / across
				var v: float = ((y + 0.5) / W - float(at[1])) / down
				var a := 0.0
				var col := ink
				if which == 2 or which == 3:
					# The jaw: below a line that rises to the ears, out to them and down under the chin, but for the lips.
					var jaw := smoothstep(0.62, 0.8, v + 0.07 * u * u) * smoothstep(2.6, 2.2, absf(u)) * smoothstep(2.25, 1.85, v)
					var lips := smoothstep(1.0, 0.75, Vector2(u / 0.62, (v - 1.0) / 0.13).length())
					a = jaw * (1.0 - lips) * (0.55 if which == 2 else 0.93)
				elif which == 4:
					a = smoothstep(1.0, 0.7, Vector2(u / 0.85, (v - 0.84 - 0.12 * u * u) / 0.1).length()) * 0.93
				elif which == 5:
					a = smoothstep(0.42, 0.3, absf(v + 0.02)) * smoothstep(2.5, 2.2, absf(u)) * 0.8
					col = Color(0.3, 0.5, 0.95)
				elif which == 6:
					for line in [0.42, 0.62]:
						a = maxf(a, smoothstep(0.07, 0.04, absf(v - line - 0.12 * absf(u))) * smoothstep(0.75, 0.9, absf(u)) * smoothstep(1.9, 1.7, absf(u)))
					a *= 0.85
					col = Color(0.95, 0.3, 0.2)
				elif which == 7:
					# From the brow down across the eye to the cheek, on their right.
					var along: float = (v + 0.55) / 1.3
					a = smoothstep(0.05, 0.02, absf(u + 0.92 + 0.18 * along)) * smoothstep(0.0, 0.08, along) * smoothstep(1.0, 0.9, along) * 0.75
					col = Color(0.92, 0.6, 0.58)
				elif which == 8:
					for side in [-1.0, 1.0]:
						a = maxf(a, smoothstep(1.0, 0.55, Vector2((u - side) / 0.52, v / 0.24).length()) * 0.85)
					col = Color(0.25, 0.2, 0.22)
				if a > 0.004:
					picture.set_pixel(x, y, Color(col.r, col.g, col.b, a))
	picture.generate_mipmaps()
	mark_pictures[key] = ImageTexture.create_from_image(picture)
	return mark_pictures[key]

## A plain thing of one colour, for what is made here and not by the pack's maker: `shape` a mesh, set at `at`.
static func _plain(shape: Mesh, colour: Color, at: Vector3, turn := Vector3.ZERO, size := Vector3.ONE) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.mesh = shape
	var look := StandardMaterial3D.new()
	look.albedo_color = colour
	look.roughness = 0.9
	m.material_override = look
	m.position = at
	m.rotation_degrees = turn
	m.scale = size
	m.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
	return m

static func _round(radius: float, high: float, top := -1.0, sides := 16) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.bottom_radius = radius
	c.top_radius = radius if top < 0.0 else top
	c.height = high
	c.radial_segments = sides
	c.rings = 0
	return c

static func _ball(radius: float) -> SphereMesh:
	var b := SphereMesh.new()
	b.radius = radius
	b.height = radius * 2.0
	b.radial_segments = 12
	b.rings = 6
	return b

static var eye_pictures := {}

## The eye's picture with its brown painted over in another colour: the dark and light of it kept.
static func _eye(from: Texture2D, which: int) -> Texture2D:
	var key := "%d %d" % [from.get_rid().get_id(), which]
	if not eye_pictures.has(key):
		var picture := from.get_image()
		if picture.is_compressed():
			picture.decompress()
		picture.convert(Image.FORMAT_RGBA8)
		var w := picture.get_width()
		var to: Color = EYES[which]
		for y in range(int(w * 0.36), int(w * 0.64)):
			for x in range(int(w * 0.36), int(w * 0.64)):
				var far := Vector2(x + 0.5, y + 0.5).distance_to(Vector2(w, w) * 0.5) / w
				var was := picture.get_pixel(x, y)
				# The iris is what is brown (redder than blue) within its ring; the pupil and the glint are left.
				var brown := clampf((was.r - was.b) * 5.0, 0.0, 1.0) * smoothstep(0.125, 0.105, far)
				picture.set_pixel(x, y, was.lerp(Color(to.r, to.g, to.b) * (was.v * 1.5), brown))
		picture.generate_mipmaps()
		eye_pictures[key] = ImageTexture.create_from_image(picture)
	return eye_pictures[key]

## Somebody out of a number: for whoever chose nothing, and for a look taken at random.
static func anybody(from: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = from
	var c := {}
	for what: String in CHOICES:
		c[what] = rng.randi() % int(CHOICES[what])
	c["hair"] = c["body"] if rng.randf() < 0.6 else rng.randi() % HAIR_CUTS.size() # mostly as their body comes
	# Most go bare-headed and unarmoured with a clean face, sleeves of the shirt's colour, and are neither giants
	# nor slight: the rest is as it falls.
	for what: String in ["head", "pauldron", "pack", "scarf", "marks"]:
		if rng.randf() < 0.7:
			c[what] = 0
	if c["body"] == 1 and c["marks"] in MARKS_HAIRY:
		c["marks"] = 0
	if rng.randf() < 0.8:
		c["arms_dye"] = c["top_dye"]
	if rng.randf() < 0.6:
		c["legs_weave"] = c["weave"]
	for what: String in ["height", "build"]:
		c[what] = clampi(2 + rng.randi_range(-1, 1) + rng.randi_range(-1, 1), 0, 4)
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
	if look.size() >= 8 and look.decode_s64(0) != 0:
		c = unpack(look)
	var which: int = c["body"]
	var sex: String = ["Male_", "Female_"][which]
	skin_colour = SKINS[c["skin"]]
	var hair: Color = HAIRS[c["hair_dye"]]
	var top_dye: Color = DYES[c["top_dye"]]
	var arms_dye: Color = DYES[c["arms_dye"]]
	var legs_dye: Color = DYES[c["legs_dye"]]
	var leather: Color = LEATHERS[c["leather"]]
	var hood: bool = c["head"] == HEAD_HOOD
	sleeve_colour = skin_colour * Color(0.86, 0.62, 0.5) if c["arms"] == 1 else Color(0.36, 0.34, 0.27) * arms_dye
	# The body first (the bones take its proportions), its hair as chosen, then each piece worn with its dye.
	var wear: Array = [[body_scenes[which], Color.WHITE]]
	var hair_look: BaseMaterial3D
	var borrowed := false
	var cut: int = HAIR_CUTS[c["hair"]][0]
	if cut != which and cut != HAIR_NONE and not hood:
		wear.append([body_scenes[cut], Color.WHITE])
		borrowed = true
	wear.append([_piece(sex + TOPS[c["top"]]), top_dye])
	if ARMS[c["arms"]] != "":
		wear.append([_piece(sex + ARMS[c["arms"]]), arms_dye])
	wear.append([_piece(sex + LEGS[c["legs"]]), legs_dye])
	wear.append([_piece(sex + FEET[c["feet"]]), leather])
	if hood:
		wear.append([_piece(sex + OVER["hood"][which]), top_dye])
	for what: String in ["pauldron", "belts", "bracers", "kneepads"]:
		if c[what] == 1:
			wear.append([_piece(sex + OVER[what][which]), Color.WHITE if what == "pauldron" else leather])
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
			if is_hair and cut == 0 and c["head"] >= HEAD_FELT:
				continue # cut short it would stand through the crown
			if k == 0 and is_hair and (cut != which or hood):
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
					var weave: int = c["legs_weave"] if String(part.name).contains("_Legs") else c["weave"]
					if String(part.name).contains("Female_Peasant_Legs"):
						weave = 0
					mine.albedo_texture = cloths[(3 if what.contains("Ranger") else 0) + weave]
					mine.albedo_color = dye
				elif what.contains("Hair"):
					mine.albedo_color = hair
					if is_hair:
						hair_look = mine
				elif what.contains("Eyes") and c["eyes"] > 0:
					mine.albedo_texture = _eye(mine.albedo_texture, c["eyes"])
				elif what.contains("Human"):
					mine.albedo_color = skin_colour
					if c["marks"] > 0:
						mine.detail_enabled = true
						mine.detail_blend_mode = BaseMaterial3D.BLEND_MODE_MUL
						mine.detail_uv_layer = BaseMaterial3D.DETAIL_UV_1
						mine.detail_albedo = _marks(which, c["marks"], hair)
				part.set_surface_override_material(m, mine)
		made.free()
	# How they are built: taller or shorter all through, broader or slighter across with the chest and arms to
	# match (the neck undoes it, so the head is its own), and the head's own shape.
	var build: Array = BUILDS[c["build"]]
	model.scale *= Vector3(build[0], 1.0, build[0]) * float(HEIGHTS[c["height"]])
	bones.set_bone_pose_scale(bones.find_bone("spine_01"), Vector3.ONE * float(build[1]))
	bones.set_bone_pose_scale(bones.find_bone("neck_01"), Vector3.ONE / float(build[1]))
	var face: Vector3 = FACES[c["face"]]
	bones.set_bone_pose_scale(bones.find_bone("Head"), Vector3(face.x / float(build[0]), face.y, face.z / float(build[0])))
	# What is made here and hung on a bone: the hair's knot, bun or tail, a hat or a band, a scarf, a pack.
	var on_head: Array[MeshInstance3D] = []
	var hat: int = c["head"]
	var more: String = HAIR_CUTS[c["hair"]][1]
	if more != "" and not hood and hair_look != null:
		var strands := (hair_look.albedo_color * Color(0.3, 0.25, 0.22)).clamp()
		if more == "knot" and hat < HEAD_FELT:
			on_head.append(_plain(_ball(0.05), strands, Vector3(0.0, 0.2, -0.07), Vector3.ZERO, Vector3(1.0, 0.9, 1.0)))
		elif more == "bun":
			on_head.append(_plain(_ball(0.055), strands, Vector3(0.0, 0.1, -0.085), Vector3.ZERO, Vector3(1.0, 1.0, 0.85)))
		elif more == "tail":
			# (A plait: knots of it one under another, each smaller.)
			for k in 6:
				on_head.append(_plain(_ball(0.036 - k * 0.0038), strands, Vector3(0.0, 0.125 - k * 0.043, -0.088 - sin(k * 0.55) * 0.03), Vector3.ZERO, Vector3(1.0, 1.15, 1.0)))
	var cloth_of := func(dye: Color) -> Color: return (Color(0.5, 0.47, 0.4) * dye).clamp()
	if hat == HEAD_FELT:
		var felt: Color = cloth_of.call(top_dye) * 0.8
		on_head.append(_plain(_round(0.185, 0.012, 0.18, 20), felt, Vector3(0.0, 0.15, 0.0), Vector3(6.0, 0.0, 0.0)))
		on_head.append(_plain(_round(0.112, 0.1, 0.095, 20), felt, Vector3(0.0, 0.2, -0.005), Vector3(6.0, 0.0, 0.0)))
		on_head.append(_plain(_round(0.114, 0.022, 0.112, 20), (Color(0.3, 0.2, 0.14) * leather).clamp(), Vector3(0.0, 0.165, -0.002), Vector3(6.0, 0.0, 0.0)))
	elif hat == HEAD_STRAW:
		var straw := Color(0.78, 0.65, 0.36)
		on_head.append(_plain(_round(0.225, 0.05, 0.1, 24), straw, Vector3(0.0, 0.16, 0.0), Vector3(5.0, 0.0, 0.0)))
		on_head.append(_plain(_round(0.112, 0.08, 0.05, 24), straw * 0.93, Vector3(0.0, 0.215, -0.005), Vector3(5.0, 0.0, 0.0)))
	elif hat == HEAD_CAP:
		var cap := SphereMesh.new()
		cap.radius = 0.108
		cap.height = 0.108
		cap.is_hemisphere = true
		cap.radial_segments = 20
		cap.rings = 8
		on_head.append(_plain(cap, cloth_of.call(top_dye), Vector3(0.0, 0.135, -0.004), Vector3(8.0, 0.0, 0.0), Vector3(1.0, 1.12, 1.16)))
	var hung := {"Head": on_head, "neck_01": [], "spine_03": []}
	if c["scarf"] == 1:
		var wrap := TorusMesh.new()
		wrap.inner_radius = 0.05
		wrap.outer_radius = 0.085
		wrap.rings = 20
		wrap.ring_segments = 8
		var red: Color = cloth_of.call(legs_dye if c["legs_dye"] != c["top_dye"] else DYES[2])
		hung["neck_01"].append(_plain(wrap, red, Vector3(0.0, 0.03, 0.012), Vector3(12.0, 0.0, 0.0), Vector3(1.0, 1.5, 1.0)))
		hung["neck_01"].append(_plain(_round(0.03, 0.1, 0.006, 6), red, Vector3(0.025, -0.03, 0.085), Vector3(10.0, 0.0, 8.0), Vector3(1.0, 1.0, 0.5)))
	if c["pack"] == 1:
		var hide := (Color(0.42, 0.3, 0.2) * leather).clamp()
		hung["spine_03"].append(_plain(_ball(0.17), hide, Vector3(0.0, -0.04, -0.19), Vector3.ZERO, Vector3(0.92, 1.12, 0.58)))
		hung["spine_03"].append(_plain(_ball(0.16), hide * 0.8, Vector3(0.0, 0.05, -0.195), Vector3.ZERO, Vector3(0.96, 0.62, 0.6)))
		hung["spine_03"].append(_plain(_ball(0.06), hide * 0.8, Vector3(0.0, -0.1, -0.275), Vector3.ZERO, Vector3(1.6, 1.0, 0.6)))
		var roll := CapsuleMesh.new()
		roll.radius = 0.052
		roll.height = 0.38
		hung["spine_03"].append(_plain(roll, cloth_of.call(DYES[11]), Vector3(0.0, 0.175, -0.19), Vector3(0.0, 0.0, 90.0)))
		for side in [-1.0, 1.0]:
			var strap := BoxMesh.new()
			strap.size = Vector3(0.035, 0.36, 0.012)
			hung["spine_03"].append(_plain(strap, hide * 0.7, Vector3(side * 0.11, 0.02, -0.02), Vector3(0.0, 0.0, 0.0), Vector3(1.0, 1.0, 1.0)))
	for bone: String in hung:
		if hung[bone].is_empty():
			continue
		var held := BoneAttachment3D.new()
		held.bone_name = bone
		bones.add_child(held)
		for thing: MeshInstance3D in hung[bone]:
			held.add_child(thing)
			meshes.append(thing)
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
