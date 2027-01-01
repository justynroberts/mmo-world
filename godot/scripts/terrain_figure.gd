class_name TerrainFigure
extends Node3D
## A person as others see them, doing whatever fits how its body moves. It is told each frame where it is and what
## it is at (`pose`), and works the rest out: how fast its feet go, which clip, and the easing from one to the next.
##
## The body is a MakeHuman person (`models/people/README.md`): a man or a woman, each one file holding the body
## and everything that body can wear, of which only what this person has on is drawn. The clips were made for
## another skeleton, the mannequin's, which still stands here unseen and plays them: each frame the turning of
## its bones is carried over to this body's, which have the same names and lie differently.

const MODEL := "res://models/people/mannequin.glb"
const MOVES := "res://models/people/moves_1.res"
const MOVES_2 := "res://models/people/moves_2.res" # Mesh2Motion's (CC0), baked by `tools/make_moves_2.gd`
const BODIES := ["res://models/people/man.glb", "res://models/people/woman.glb"]
const EYE_PICTURES := "res://models/people/eyes/%s_eye.png"

const ROUND := ["Idle", "Walk", "Jog_Fwd", "Sprint", "Crouch_Fwd", "Crouch_Idle", "Jump", "Swim_Fwd", "Swim_Idle", "Idle_Talking",
	"Idle_FoldArms", "Dance", "Sitting_Idle", "idle-listening", "freefall", "walk-backwards", "strafe-left", "strafe-right", "climb-wall"]
const TALL := 1.83          # the mannequin's own height, in metres
const BLEND := 0.22         # seconds from one clip into the next

# What each clip's feet cover in a second played as made, so they neither slide nor skate.
const STRIDE := {"walk-backwards": 1.2, "strafe-left": 1.3, "strafe-right": 1.3, "Walk": 1.5, "Jog_Fwd": 3.6, "Sprint": 6.2, "Crouch_Fwd": 1.1, "Swim_Fwd": 1.4}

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
const PICK_TURN := Vector3(90.0, 0.0, 0.0)
const PICK_AT := Vector3(0.0, 0.0, 0.0)

static var scene: PackedScene
static var body_scenes: Array = []
static var skin_shader: Shader
static var hair_shader: Shader
static var cloth_shader: Shader
static var pictures := {}

# What a person is and has on, choice by choice: each a number under the count beside its name, the whole of it
# one number that travels in eight bytes (`pack`). The order is the wire's: add at the end only.
const CHOICES := {"body": 2, "skin": 8, "hair": 20, "hair_dye": 10, "beard": 6, "eyes": 8, "height": 5, "build": 5, "face": 8, "age": 3,
	"top": 11, "top_dye": 12, "legs": 4, "legs_dye": 12, "feet": 7, "head": 6, "cape": 3, "trim_dye": 12,
	"patch": 2, "gloves": 2, "scarf": 2}

# Everything in a body's file, by what it is for. Each: the piece's name there, what to call it, how much its
# picture is lifted when it takes a dye (0: it keeps the colours it was made in), which bit says the body under
# it is not drawn (-1: none), and whether a newcomer may have it from the start (the rest is come by in the
# world: made, found or given).
const TOPS := [["", "None", 0.0, -1, true], ["top__1763", "Tunic", 1.0, 0, true], ["top__657", "Wrap", 1.0, 1, true],
	["top__1774", "Laced shirt", 1.0, 2, true], ["top__1187", "Knitted", 2.6, 3, false], ["top__1849", "Jerkin", 1.0, 4, false],
	["top__144", "Belted tunic", 0.0, 5, false], ["top__2617", "Mail", 0.0, 6, false], ["top__3238", "Habit", 0.0, 7, false],
	["top__143", "Apron dress", 0.0, 8, false], ["top__145", "Corded", 0.0, 9, false]]
const LEGS := [["", "None", 0.0, -1, true], ["legs__27", "Loose", 1.0, 10, true], ["legs__1194", "Wool", 2.4, 11, true],
	["legs__2618", "Hide", 0.0, 12, false]]
const FEET := [["", "Bare", 0.0, -1, true], ["feet__1700", "Cloth shoes", 0.0, 13, true], ["feet__1743", "Ankle boots", 0.0, 14, true],
	["feet__2548", "Boots", 0.0, 15, false], ["feet__2619", "Bound boots", 0.0, 16, false], ["feet__130", "High boots", 0.0, 17, false],
	["feet__3184", "Hose", 1.0, 18, false]]
const HEADS := [["", "Bare", 0.0, -1, true], ["head__24", "Brimmed hat", 1.0, -1, true], ["head__78", "Cap", 1.0, -1, false],
	["head__228", "Headcloth", 1.0, -1, true], ["head__3235", "Hood", 0.0, -1, false], ["head__3237", "Hood down", 0.0, -1, false]]
const CAPES := [["", "None", 0.0, -1, true], ["cape__2406", "Cloak", 3.2, -1, false], ["cape__2411", "Long cloak", 0.0, -1, false]]
const GLOVES := ["hands__1852", 19]
const HAIR_CUTS := [["", "None"], ["hair__short02", "Cropped"], ["hair__short03", "Fringe"], ["hair__short04", "Slick"], ["hair__2892", "Short"],
	["hair__2445", "Curls"], ["hair__afro01", "Round"], ["hair__long01", "Long"], ["hair__ponytail01", "Tail"], ["hair__2893", "Straight"],
	["hair__174", "Shaggy"], ["hair__1471", "Wild"], ["hair__200", "Plait"], ["hair__1334", "Loose plait"], ["hair__2477", "Bun"],
	["hair__3542", "Top knot"], ["hair__2616", "Shaven"], ["hair__bob01", "Bob"], ["hair__1669", "Cut straight"], ["hair__braid01", "Braid"]]
const HAIR_SHORT := [0, 1, 2, 3, 4, 16]   # what a hat goes on over; the rest is hidden under one
const BEARDS := [["", "None"], ["beard__877", "Full"], ["beard__2356", "Chin"], ["beard__2614", "Long"], ["beard__2615", "Moustache"],
	["beard__2356+beard__2615", "Goatee"]] # (a chin beard and a moustache, worn together)
const EYES := ["brown", "blue", "bluegreen", "brownlight", "deepblue", "green", "grey", "ice"]
const EYE_COLOURS := [Color(0.36, 0.22, 0.12), Color(0.36, 0.52, 0.74), Color(0.3, 0.55, 0.56), Color(0.55, 0.4, 0.2), Color(0.16, 0.28, 0.55),
	Color(0.32, 0.5, 0.3), Color(0.5, 0.54, 0.56), Color(0.66, 0.78, 0.86)]
# Dyes: the first five are what undyed and easily dyed cloth comes in, and a newcomer's to choose from; the
# bright ones are made or found.
const DYES := [Color(0.80, 0.76, 0.66), Color(0.40, 0.29, 0.20), Color(0.44, 0.44, 0.43), Color(0.35, 0.41, 0.24), Color(0.64, 0.49, 0.25),
	Color(0.72, 0.15, 0.11), Color(0.15, 0.30, 0.68), Color(0.88, 0.70, 0.14), Color(0.14, 0.52, 0.21), Color(0.48, 0.19, 0.58),
	Color(0.09, 0.09, 0.10), Color(0.94, 0.94, 0.92)]
const DYES_PLAIN := 5
# Skin: which people's photographed skin (there is one for each of three, at three ages, for a man and a woman:
# `models/people/skins`), and what it is tinted by.
const SKINS := [["caucasian", Color(1.0, 0.95, 0.91)], ["caucasian", Color(0.93, 0.83, 0.76)], ["asian", Color(1.0, 0.96, 0.92)],
	["asian", Color(0.86, 0.77, 0.7)], ["caucasian", Color(0.74, 0.61, 0.53)], ["african", Color(1.25, 1.2, 1.16)],
	["african", Color(1.0, 0.98, 0.97)], ["african", Color(0.72, 0.7, 0.69)]]
const SKIN_SHOWN := [Color(0.9, 0.72, 0.62), Color(0.84, 0.62, 0.5), Color(0.86, 0.7, 0.56), Color(0.74, 0.57, 0.43), Color(0.64, 0.44, 0.33),
	Color(0.5, 0.34, 0.25), Color(0.38, 0.25, 0.19), Color(0.26, 0.17, 0.13)]
const AGES := ["young", "middleage", "old"]
const AGE_SHAPES := ["", "mid", "old"]
# Faces: the first as the body was made, then two of other peoples', then five more by their features.
const FACE_SHAPES := ["", "f1", "f2", "f3", "f4", "f5", "f6", "f7"]
const SKIN_PICTURES := "res://models/people/skins/%s_%s_%s.webp"
const HAIRS := [Color(0.19, 0.13, 0.09), Color(0.33, 0.22, 0.13), Color(0.08, 0.07, 0.07), Color(0.62, 0.46, 0.24), Color(0.74, 0.66, 0.46),
	Color(0.5, 0.2, 0.1), Color(0.66, 0.3, 0.12), Color(0.36, 0.36, 0.36), Color(0.6, 0.6, 0.58), Color(0.26, 0.18, 0.16)]
# Stature and build: how tall (of the height asked for) and how wide, with how deep the chest is. And the head.
const HEIGHTS := [0.92, 0.96, 1.0, 1.04, 1.08]
const BUILDS := [[0.9, 0.95], [0.95, 0.98], [1.0, 1.0], [1.06, 1.03], [1.12, 1.07]]

# Each bone carried over from the mannequin, and the bone after it along the limb (which says how it lies at rest).
const CHAIN := {"pelvis": "spine_01", "spine_01": "spine_02", "spine_02": "spine_03", "spine_03": "neck_01", "neck_01": "head", "head": "",
	"clavicle_l": "upperarm_l", "upperarm_l": "lowerarm_l", "lowerarm_l": "hand_l", "hand_l": "middle_01_l",
	"clavicle_r": "upperarm_r", "upperarm_r": "lowerarm_r", "lowerarm_r": "hand_r", "hand_r": "middle_01_r",
	"thigh_l": "calf_l", "calf_l": "foot_l", "foot_l": "ball_l", "ball_l": "",
	"thigh_r": "calf_r", "calf_r": "foot_r", "foot_r": "ball_r", "ball_r": ""}
const FINGERS := ["thumb", "index", "middle", "ring", "pinky"]

var from: Skeleton3D          # the mannequin's bones, which the clips move
var bones: Skeleton3D         # this body's, which are seen
var carried: Array = []       # [bone here, bone there, its parent here, the turn from their rest to ours]
var shape: Node3D             # the body that is seen, which leans
var hips := 1.0               # how much higher or lower this body's hips are than the mannequin's
var top_piece := ""           # what is on the arms, for whoever draws only an arm

# The things to wear that are come by, in the order the rules keep them (`terrain::craft::WEARS`: a bit each
# in what somebody owns): the choice and which of it. The hood is worn up or down. A dye is for any cloth.
const OWNED := [["top", 4], ["top", 5], ["top", 6], ["top", 7], ["top", 8], ["top", 9], ["top", 10], ["legs", 3],
	["feet", 3], ["feet", 4], ["feet", 5], ["feet", 6], ["head", 2], ["head", 4], ["cape", 1], ["cape", 2],
	["gloves", 1], ["patch", 1], ["dye", 5], ["dye", 6], ["dye", 7], ["dye", 8], ["dye", 9], ["dye", 10], ["dye", 11]]
const DYED := ["top_dye", "legs_dye", "trim_dye"]

## Whether somebody who owns `owns` may have this on: what a newcomer may, and what is theirs.
static func theirs(what: String, k: int, owns: int) -> bool:
	var lists := {"top": TOPS, "legs": LEGS, "feet": FEET, "head": HEADS, "cape": CAPES}
	if what in DYED:
		if k < DYES_PLAIN:
			return true
		what = "dye"
	elif lists.has(what):
		if lists[what][k][4]:
			return true
		if what == "head" and k == 5:
			k = 4
	elif not what in ["gloves", "patch"] or k == 0:
		return true
	var at := OWNED.find([what, k])
	return at >= 0 and owns >> at & 1 == 1

## A look with whatever is not theirs taken off: `under` is what they have on instead (a newcomer's clothes).
static func allowed(c: Dictionary, owns: int, under := {}) -> Dictionary:
	var plain := {"top": 1, "legs": 1, "feet": 1}
	var out := c.duplicate()
	for what: String in c:
		if not theirs(what, c[what], owns):
			out[what] = under.get(what, c[what] % DYES_PLAIN if what in DYED else plain.get(what, 0))
	return out

static func pack(c: Dictionary) -> PackedByteArray:
	var n := 0
	for what: String in CHOICES:
		n = n * int(CHOICES[what]) + int(c.get(what, 0)) % int(CHOICES[what])
	var b := PackedByteArray([0, 0, 0, 0, 0, 0, 0, 0])
	b.encode_s64(0, n + 1)
	return b

## `was`: how many of some choices there were when it was packed, where that is fewer than now (a look kept
## from before a choice was added).
static func unpack(b: PackedByteArray, was := {}) -> Dictionary:
	var n: int = absi(b.decode_s64(0)) - 1
	var c := {}
	var order := CHOICES.keys()
	for k in range(order.size() - 1, -1, -1):
		var many := int(was.get(order[k], CHOICES[order[k]]))
		c[order[k]] = n % many
		n /= many
	return c


## Somebody out of a number: for whoever chose nothing, and for a look taken at random. `plain`: only what a
## newcomer may have.
static func anybody(seed_of: int, plain := false) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_of
	var c := {}
	for what: String in CHOICES:
		c[what] = rng.randi() % int(CHOICES[what])
	# Dressed, and mostly plainly: a top, something on the legs unless the top is long, mostly shod.
	var lists := {"top": TOPS, "legs": LEGS, "feet": FEET, "head": HEADS, "cape": CAPES}
	for what: String in lists:
		var may: Array = []
		for k in lists[what].size():
			if (k > 0 or what in ["head", "cape"]) and (lists[what][k][4] or (not plain and rng.randf() < 0.35)):
				may.append(k)
		c[what] = may[rng.randi() % may.size()]
	for what: String in ["head", "cape", "patch", "gloves", "scarf"]:
		if rng.randf() < (0.97 if what == "patch" else 0.75):
			c[what] = 0
	if plain:
		c["cape"] = 0; c["patch"] = 0; c["gloves"] = 0
	for what: String in ["top_dye", "legs_dye", "trim_dye"]:
		if plain or rng.randf() < 0.7:
			c[what] = rng.randi() % DYES_PLAIN
	if c["body"] == 1 or rng.randf() < 0.6:
		c["beard"] = 0
	if c["hair"] == 0 and rng.randf() < 0.8:
		c["hair"] = 1 + rng.randi() % (HAIR_CUTS.size() - 1)
	# A face goes mostly with the skin of its people; most are young or in their middle years.
	c["skin"] = rng.randi() % SKINS.size()
	var people := {"caucasian": 0, "african": 1, "asian": 2}
	c["face"] = int(people[SKINS[c["skin"]][0]]) if rng.randf() < 0.45 else (3 + rng.randi() % 5 if rng.randf() < 0.8 else rng.randi() % 3)
	c["age"] = [0, 0, 0, 1, 1, 2][rng.randi() % 6]
	if c["age"] == 2 and rng.randf() < 0.7:
		c["hair_dye"] = 7 + rng.randi() % 2
	for what: String in ["height", "build"]:
		c[what] = clampi(2 + rng.randi_range(-1, 1) + rng.randi_range(-1, 1), 0, 4)
	return c

## The piece of the skin's picture a face from a photograph lies over: `FACE_RECT` as `scripts/face_from_photo.py --layout` prints it.
const FACE_RECT := Rect2(0.7911, 0.3941, 0.9599 - 0.7911, 0.6186 - 0.3941)
const FACE_KEPT := "user://own_face.png" # (face.png was an earlier kind, in the photograph's own colours)

## A face made by `scripts/face_from_photo.py`, read from a file: or null if there is none there.
static func face_of(path: String) -> Texture2D:
	if not FileAccess.file_exists(path):
		return null
	var picture := Image.load_from_file(path)
	if picture == null or picture.is_empty():
		return null
	picture.generate_mipmaps()
	var face := ImageTexture.create_from_image(picture)
	# And how the head is shaped to it, from beside it.
	var told: Variant = JSON.parse_string(FileAccess.get_file_as_string(path.get_basename() + ".json")) if FileAccess.file_exists(path.get_basename() + ".json") else null
	if told is Dictionary and told.get("fit") is Array:
		face.set_meta("fit", PackedInt32Array(told["fit"]))
	return face

const FIT := "res://models/people/face_fit.json"
static var fit_told: Variant

## A mesh pushed as a face's fit says (`face_from_photo.py` `fit`: whole numbers, three to each mark of
## `face_fit.json`), for a part that lies `to` away from the body it is of, whose head's bone is at `head`.
static func fitted(mesh: ArrayMesh, to: Transform3D, head: Vector3, woman: bool, fit: PackedInt32Array) -> ArrayMesh:
	if fit_told == null:
		fit_told = JSON.parse_string(FileAccess.get_file_as_string(FIT)) if FileAccess.file_exists(FIT) else {}
	var marks: Array = fit_told.get("woman" if woman else "man", [])
	if marks.is_empty() or fit.size() != marks.size() * 3:
		return mesh
	var at := PackedVector3Array()
	var push := PackedVector3Array()
	var unit: float = fit_told["unit"]
	for k in marks.size():
		at.append(head + Vector3(marks[k][0], marks[k][1], marks[k][2]))
		push.append(Vector3(fit[k * 3], fit[k * 3 + 1], fit[k * 3 + 2]) * unit)
	var out := ArrayMesh.new()
	out.blend_shape_mode = mesh.blend_shape_mode
	for k in mesh.get_blend_shape_count():
		out.add_blend_shape(mesh.get_blend_shape_name(k))
	for k in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(k)
		arrays[Mesh.ARRAY_VERTEX] = TerrainWorld.warp(arrays[Mesh.ARRAY_VERTEX], to, at, push, fit_told["reach"])
		out.add_surface_from_arrays(mesh.surface_get_primitive_type(k), arrays, mesh.surface_get_blend_shape_arrays(k), {},
			mesh.surface_get_format(k) & (Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS | Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE))
		out.surface_set_material(k, mesh.surface_get_material(k))
		out.surface_set_name(k, mesh.surface_get_name(k))
	return out

## That face small enough to send to the others (`voxel_net::msg::PIC_MOST`): or nothing, with none there.
static func face_to_send(path: String) -> PackedByteArray:
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	var picture := Image.load_from_file(path)
	if picture == null or picture.is_empty():
		return PackedByteArray()
	picture.resize(384, 384, Image.INTERPOLATE_LANCZOS)
	# Before the picture, how the head is shaped to it: how many marks, and three numbers to each.
	var whole := face_of(path)
	var fit: PackedInt32Array = whole.get_meta("fit", PackedInt32Array()) if whole != null else PackedInt32Array()
	var first := PackedByteArray([fit.size() / 3])
	for v in fit:
		first.resize(first.size() + 2)
		first.encode_s16(first.size() - 2, clampi(v, -32767, 32767))
	for quality in [0.86, 0.75, 0.6, 0.45]:
		var bytes := first + picture.save_webp_to_buffer(true, quality)
		if bytes.size() <= 48000:
			return bytes
	return PackedByteArray()

## And one that was sent, as a face to wear: or null if it is not a picture.
static func face_sent(bytes: PackedByteArray) -> Texture2D:
	var picture := Image.new()
	if bytes.is_empty() or bytes.size() < 1 + bytes[0] * 6:
		return null
	var fit := PackedInt32Array()
	for k in bytes[0] * 3:
		fit.append(bytes.decode_s16(1 + k * 2))
	bytes = bytes.slice(1 + bytes[0] * 6)
	if bytes.is_empty() or picture.load_webp_from_buffer(bytes) != OK or picture.is_empty() or picture.get_width() > 1024 or picture.get_height() > 1024:
		return null
	picture.generate_mipmaps()
	var face := ImageTexture.create_from_image(picture)
	if fit.size() > 0:
		face.set_meta("fit", fit)
	return face

static func _picture(path: String) -> Texture2D:
	if not pictures.has(path):
		pictures[path] = load(path) if ResourceLoader.exists(path) else null
	return pictures[path]

## `fine` is for a figure looked at closely and alone (the first screen): its skin in relief.
## `face`: their own, from a photograph (`face_of`), worn over the skin's.
func _init(height: float, tint: Color, look := PackedByteArray(), fine := false, face: Texture2D = null) -> void:
	if scene == null:
		scene = load(MODEL)
		skin_shader = load("res://scripts/person_skin.gdshader")
		hair_shader = load("res://scripts/person_hair.gdshader")
		cloth_shader = load("res://scripts/person_cloth.gdshader")
		for file in BODIES:
			body_scenes.append(load(file))
	# The mannequin: only its bones and its clips, none of it seen.
	var model := scene.instantiate() as Node3D
	model.scale = Vector3.ONE * (height / TALL)
	model.rotation.y = PI # made facing +z; a body here faces -z
	add_child(model)
	player = model.find_child("AnimationPlayer", true, false)
	# The body comes with the second library's clips; the first's (walking, running, swimming) were baked for it
	# by `tools/make_moves.gd`. Every figure shares the one library, so they are put in once.
	var clips := player.get_animation_library("")
	if not clips.has_animation("Walk"):
		for file: String in [MOVES, MOVES_2]:
			var more: AnimationLibrary = load(file)
			for name in more.get_animation_list():
				if not clips.has_animation(name):
					clips.add_animation(name, more.get_animation(name))
		for name in ROUND:
			clips.get_animation(name).loop_mode = Animation.LOOP_LINEAR
		for row: Array in EMOTES:
			if row[2] and row[1] != "Death01":
				clips.get_animation(row[1]).loop_mode = Animation.LOOP_LINEAR
	from = model.find_child("Skeleton3D", true, false) as Skeleton3D
	for found: Node in model.find_children("*", "MeshInstance3D", true, false):
		found.queue_free()
	# Nobody the same: as they chose (`look`), or with no choice made, somebody out of the colour they were given.
	var c := anybody(int(absf(tint.r * 7.3 + tint.g * 13.7 + tint.b * 29.1) * 100003.0))
	if look.size() >= 8 and look.decode_s64(0) != 0:
		c = unpack(look)
	skin_colour = SKINS[c["skin"]][1]
	var skin_picture := _picture(SKIN_PICTURES % [AGES[c["age"]], SKINS[c["skin"]][0], ["male", "female"][c["body"]]])
	var shaped := {} # the shapes of this face and age, and how far each is on
	if FACE_SHAPES[c["face"]] != "":
		shaped[FACE_SHAPES[c["face"]]] = 1.0
	if AGE_SHAPES[c["age"]] != "":
		shaped[AGE_SHAPES[c["age"]]] = 1.0
	var hair: Color = HAIRS[c["hair_dye"]]
	var top: Array = TOPS[c["top"]]
	var legs: Array = LEGS[c["legs"]]
	var feet: Array = FEET[c["feet"]]
	var head: Array = HEADS[c["head"]]
	var cape: Array = CAPES[c["cape"]]
	# A habit or a dress is the whole of what is worn below; a hood goes with nothing else on the head.
	var long_top: bool = top[0] in ["top__3238", "top__143", "top__144"]
	if long_top:
		legs = LEGS[0]
	var cut: String = HAIR_CUTS[c["hair"]][0]
	if head[0] == "head__3235" or head[0] == "head__228" or (head[0] in ["head__24", "head__78"] and not (c["hair"] in HAIR_SHORT)):
		cut = ""
	top_piece = top[0]
	sleeve_colour = SKIN_SHOWN[c["skin"]] if top[0] == "" else (DYES[c["top_dye"]] if top[2] > 0.0 else Color(0.3, 0.27, 0.22))
	# What is on, by its name in the file: and the dye each takes, if it takes one.
	var on := {"eyes__high-poly": null, "brows": hair * 0.8, "lashes": Color(0.05, 0.04, 0.04)}
	if face != null:
		on.erase("brows") # the photograph has their own
	# Nobody is bare: what is worn under the rest is always there, and drawn wherever nothing lies over it.
	if legs[0] == "" and not long_top:
		on["under__579"] = null
	if c["body"] == 1 and top[0] in ["", "top__1849"]:
		on["under__21"] = null
	var worn := 0
	for pair: Array in [[top, "top_dye"], [legs, "legs_dye"], [feet, "legs_dye"], [head, "trim_dye"], [cape, "trim_dye"]]:
		var piece: Array = pair[0]
		if piece[0] == "":
			continue
		on[piece[0]] = [DYES[c[pair[1]]], piece[2]] if piece[2] > 0.0 else null
		if piece[3] >= 0:
			worn |= 1 << int(piece[3])
	if c["gloves"] == 1:
		on[GLOVES[0]] = null
		worn |= 1 << int(GLOVES[1])
	if c["scarf"] == 1:
		on["neck__73"] = [DYES[c["trim_dye"]], 1.0]
	if c["patch"] == 1:
		on["face__2510"] = null
	if cut != "":
		on[cut] = hair
	for piece: String in String(BEARDS[c["beard"]][0]).split("+", false):
		on[piece] = hair
	# One garment over another: the one over is let out a little and the one under taken in, or they lie in the
	# same place and show through each other.
	var lets := {}
	if top[0] != "" and legs[0] != "":
		lets[top[0]] = 0.006
		lets[legs[0]] = -0.008
	if top[0] != "" and feet[0] != "" and long_top:
		lets[top[0]] = 0.006
	if legs[0] != "" and feet[0] != "":
		lets[feet[0]] = 0.004
	if cape[0] != "":
		lets[cape[0]] = 0.015
	var body := (body_scenes[c["body"]] as PackedScene).instantiate() as Node3D
	body.rotation.y = PI
	add_child(body)
	shape = body
	bones = body.find_child("Skeleton3D", true, false) as Skeleton3D
	# As tall as asked: by where the head's bone is, which on a body 1.8 tall is at 1.6.
	var crown := bones.get_bone_global_rest(bones.find_bone("head")).origin.y
	var build: Array = BUILDS[c["build"]]
	body.scale = Vector3(build[0], 1.0, build[0]) * (height * 0.875 / crown) * float(HEIGHTS[c["height"]])
	for found: Node in body.find_children("*", "MeshInstance3D", true, false):
		var part := found as MeshInstance3D
		var what := String(part.name)
		var key := what
		for known: String in on:
			if what.begins_with(known):
				key = known
		if what != "body" and not on.has(key):
			part.free()
			continue
		meshes.append(part)
		# The head shaped as their own face is: this part of it, with whatever is on it.
		if face != null and face.has_meta("fit") and part.mesh is ArrayMesh:
			var to := Transform3D.IDENTITY
			var up: Node = part
			while up != body:
				to = (up as Node3D).transform * to
				up = up.get_parent()
			var bone_to := Transform3D.IDENTITY
			up = bones
			while up != body:
				bone_to = (up as Node3D).transform * bone_to
				up = up.get_parent()
			part.mesh = fitted(part.mesh, to, bone_to * bones.get_bone_global_rest(bones.find_bone("head")).origin, c["body"] == 1, face.get_meta("fit"))
		part.extra_cull_margin = 1.0
		part.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		for shape: String in shaped:
			var at := part.find_blend_shape_by_name(shape)
			if at >= 0:
				part.set_blend_shape_value(at, shaped[shape])
		for k in part.mesh.get_surface_count():
			var as_made := part.mesh.surface_get_material(k) as BaseMaterial3D
			if as_made == null:
				continue
			if what == "body":
				var skin := ShaderMaterial.new()
				skin.shader = skin_shader
				skin.set_shader_parameter("albedo_tex", skin_picture if skin_picture != null else as_made.albedo_texture)
				skin.set_shader_parameter("tint", skin_colour)
				skin.set_shader_parameter("worn", worn)
				if face != null:
					skin.set_shader_parameter("face_tex", face)
					skin.set_shader_parameter("face_rect", Vector4(FACE_RECT.position.x, FACE_RECT.position.y, 1.0 / FACE_RECT.size.x, 1.0 / FACE_RECT.size.y))
					skin.set_shader_parameter("has_face", true)
				skin.set_shader_parameter("relief", 0.005 if fine else 0.0)
				part.set_surface_override_material(k, skin)
			elif on[key] is Color:
				var strands := ShaderMaterial.new()
				strands.shader = hair_shader
				strands.set_shader_parameter("albedo_tex", as_made.albedo_texture)
				strands.set_shader_parameter("colour", on[key])
				strands.set_shader_parameter("normal_tex", as_made.normal_texture)
				strands.set_shader_parameter("has_normal", as_made.normal_texture != null)
				part.set_surface_override_material(k, strands)
			elif on[key] is Array:
				var cloth := ShaderMaterial.new()
				cloth.shader = cloth_shader
				cloth.set_shader_parameter("albedo_tex", as_made.albedo_texture)
				cloth.set_shader_parameter("normal_tex", as_made.normal_texture)
				cloth.set_shader_parameter("has_normal", as_made.normal_texture != null)
				cloth.set_shader_parameter("dye", on[key][0])
				cloth.set_shader_parameter("grow", float(lets.get(key, 0.0)))
				part.set_surface_override_material(k, cloth)
			else:
				var plain := as_made.duplicate() as BaseMaterial3D
				plain.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS if key.begins_with("eyes") else BaseMaterial3D.TRANSPARENCY_DISABLED
				plain.cull_mode = BaseMaterial3D.CULL_DISABLED
				plain.metallic_specular = 0.3
				if lets.has(key):
					plain.grow = true
					plain.grow_amount = lets[key]
				plain.roughness = maxf(plain.roughness, 0.6)
				if key.begins_with("eyes"):
					var iris := _picture(EYE_PICTURES % EYES[c["eyes"]])
					if iris != null:
						plain.albedo_texture = iris
					plain.roughness = 0.25
					plain.albedo_color = Color(0.7, 0.68, 0.66)
				part.set_surface_override_material(k, plain)
	# Deeper or shallower in the chest, and the head its own shape: on the bones, where no clip reaches.
	var chest := bones.find_bone("spine_01")
	bones.set_bone_pose_scale(chest, Vector3(1.0, 1.0, build[1]))
	bones.set_bone_pose_scale(bones.find_bone("neck_01"), Vector3(1.0, 1.0, 1.0 / build[1]))
	# Which of this body's bones follow which of the mannequin's: parents before children, as the skeleton lists
	# them, each with the turn that lays their bone at rest along ours.
	var names := CHAIN.duplicate()
	for side in ["l", "r"]:
		for finger: String in FINGERS:
			for k in [1, 2, 3]:
				names["%s_0%d_%s" % [finger, k, side]] = "%s_0%d_%s" % [finger, k + 1, side] if k < 3 else ""
	var turn_of := {}
	for b in bones.get_bone_count():
		var name := bones.get_bone_name(b)
		if not names.has(name):
			continue
		var theirs := from.find_bone("Head" if name == "head" else name)
		if theirs < 0:
			continue
		var turn := Quaternion.IDENTITY
		var next := bones.find_bone(names[name]) if names[name] != "" else -1
		var their_next := from.find_bone("Head" if names[name] == "head" else String(names[name])) if names[name] != "" else -1
		if next >= 0 and their_next >= 0:
			var ours := (bones.get_bone_global_rest(next).origin - bones.get_bone_global_rest(b).origin).normalized()
			var want := (from.get_bone_global_rest(their_next).origin - from.get_bone_global_rest(theirs).origin).normalized()
			turn = Quaternion(ours, want)
		elif turn_of.has(bones.get_bone_parent(b)):
			turn = turn_of[bones.get_bone_parent(b)]
		turn_of[b] = turn
		carried.append([b, theirs, bones.get_bone_parent(b), turn, bones.get_bone_global_rest(b).basis.get_rotation_quaternion(),
			from.get_bone_global_rest(theirs).basis.get_rotation_quaternion().inverse()])
	hips = bones.get_bone_global_rest(bones.find_bone("pelvis")).origin.y / from.get_bone_global_rest(from.find_bone("pelvis")).origin.y
	# The pick: in this body's hand, lying in it as it lay in the mannequin's.
	var hand := bones.find_bone("hand_r")
	var held := BoneAttachment3D.new()
	held.bone_name = "hand_r"
	bones.add_child(held)
	pick = _make_pick()
	var as_held := Transform3D(Basis.from_euler(PICK_TURN * PI / 180.0), PICK_AT)
	var lies := (Basis(turn_of[hand] as Quaternion) * bones.get_bone_global_rest(hand).basis.orthonormalized()).inverse() * from.get_bone_global_rest(from.find_bone("hand_r")).basis.orthonormalized() * as_held.basis
	pick.transform = Transform3D(lies, Vector3.ZERO)
	pick.scale = Vector3.ONE / body.scale.y * (height / TALL)
	pick.visible = false
	held.add_child(pick)
	_play(stands, 1.0)

## Stood as its clip has it from the first frame it is seen: left to the next frame, the body is drawn once as it
## was made, arms out.
func _ready() -> void:
	settle(0.0)

## How far through its clip the body is, and put that far through it: so one figure can take over from another
## in the middle of a breath.
func clip_at() -> float:
	return player.current_animation_position if player.is_playing() else 0.0

func settle(at: float) -> void:
	if player.current_animation != "":
		player.seek(fmod(at, maxf(player.current_animation_length, 0.01)), true)
	carry()
	bones.force_update_all_bone_transforms()

func _process(_delta: float) -> void:
	carry()

## Stands this body as the mannequin stands now.
func carry() -> void:
	var stands := {} # each bone of this body, as it now lies in the body's own space
	for row: Array in carried:
		var b: int = row[0]
		var parent: int = row[2]
		var moved: Quaternion = from.get_bone_global_pose(row[1]).basis.get_rotation_quaternion() * (row[5] as Quaternion)
		var now: Quaternion = moved * (row[3] as Quaternion) * (row[4] as Quaternion)
		stands[b] = now
		var under: Quaternion = stands[parent] if stands.has(parent) else (bones.get_bone_global_rest(parent).basis.get_rotation_quaternion() if parent >= 0 else Quaternion.IDENTITY)
		bones.set_bone_pose_rotation(b, (under.inverse() * now).normalized())
		if b == carried[0][0]:
			# The hips go up and down and side to side with the step, as far as this body's legs are long.
			var gone := from.get_bone_global_pose(row[1]).origin - from.get_bone_global_rest(row[1]).origin
			var base := bones.get_bone_global_rest(parent) if parent >= 0 else Transform3D.IDENTITY
			bones.set_bone_pose_position(b, base.affine_inverse() * (bones.get_bone_global_rest(b).origin + gone * hips))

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
var drawn_on := 1 # the render layers its meshes are on (the player's own body: one its lamp throws no shadows of)

func shadow_only(yes: bool) -> void:
	for part in meshes:
		part.layers = drawn_on
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if yes else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	# Its pick too, or the owner sees it swing in front of them beside the one in their hand.
	for found: Node in pick.find_children("*", "MeshInstance3D", true, false):
		(found as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if yes else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		(found as MeshInstance3D).layers = drawn_on

## A thing done once over whatever else the body is at: a blow at the ground.
func act(what: String) -> void:
	if clock < busy_until - 0.12 and clip == what:
		return
	var rate := float(HASTE.get(what, 1.3))
	emote(0)
	clip = ""
	pick.visible = what == DIG
	_play(what, rate)
	busy_until = clock + player.get_animation(what).length / rate * 0.85

## Things done to be seen, by number from 1 (0 is nothing): [what it is called, the clip, whether it goes on until
## they move, the clip played first]. From the three libraries here, all CC0. Their order is what travels
## (`voxel_net::msg::Input::emote`): add to the end.
const EMOTES := [["Nod", "Yes", false, ""], ["Shake head", "Idle_No", false, ""], ["Talk", "Idle_Talking", true, ""],
	["Fold arms", "Idle_FoldArms", true, ""], ["Dance", "Dance", true, ""], ["Sit", "Sitting_Idle", true, "Sitting_Enter"],
	["Lie down", "Death01", true, ""],
	["Wave", "greeting", false, ""], ["Bow", "bow", false, ""], ["Salute", "salute", false, ""], ["Clap", "clapping", true, ""],
	["Cheer", "cheer-two-arms", true, ""], ["Hurrah", "cheer-one-arms", false, ""], ["Victory", "victory", false, ""],
	["Fist pump", "victory-fist-pump", false, ""], ["Angry", "angry", false, ""], ["Confused", "confused", false, ""],
	["Dizzy", "dizzy", true, ""], ["Shiver", "shiver", true, ""], ["Cry", "sit-ground-crying", true, ""],
	["Insult", "insult", false, ""], ["Refuse", "reject", false, ""], ["Call for help", "help-two-arms", true, ""],
	["Beckon", "help-one-arm", false, ""], ["Sit on the ground", "sit-ground-idle", true, ""], ["Kneel", "kneel", true, ""],
	["Meditate", "meditate", true, ""], ["Pray", "pray", true, ""], ["Sleep", "sleeping", true, ""],
	["Listen", "idle-listening", true, ""], ["Tired", "tired-hunched", true, ""], ["Hurt", "idle-hurt", true, ""],
	["Step dance", "dance-simple", true, ""], ["Arm pump", "dance-arm-pump", true, ""], ["Body roll", "dance-body-roll", true, ""],
	["Charleston", "dance-charleston", true, ""], ["Hip dance", "dance-reach-hip", true, ""], ["Moonwalk", "moonwalk", true, ""],
	["Sing", "singing", true, ""], ["Play guitar", "guitar-playing", true, ""], ["Drum", "drumming", true, ""],
	["Jumping jacks", "jumping-jacks", true, ""], ["Push-ups", "pushup", true, ""], ["Backflip", "backflip", false, ""],
	["Dab", "dab", false, ""], ["Knock", "knock", false, ""], ["Hammer", "hammering", true, ""], ["Shovel", "shovel-dig", true, ""],
	["Chop", "chop-wood", true, ""], ["Cast a line", "fishing-cast", false, ""], ["Reel in", "fishing-reel", true, ""],
	["Pick up", "pick-up", false, ""], ["Shake off", "idle-shakeoff", false, ""], ["Yell", "zombie-yell", false, ""]]
const LEAP := "jump-running" # how they are in the air
var emoting := 0
## The clip they are first stood in (the game's own standing is "Idle", feet apart and fists out, ready to go:
## the first screen asks for an easier one). Set before they are put in the tree.
var stands := "Idle"            # which of `EMOTES` the body is at, from 1
var emote_until := 0.0      # when one done once is over
var last_speed := 0.0
var last_yaw := 0.0
var lean := Vector2.ZERO    # forward and to the side, in turns of the body: into a run and into a bend
var air_for := 0.0

## Begins one of `EMOTES` (from 1), or with 0 leaves off. Asked again for the one it is at, it goes on as it was.
func emote(which: int) -> void:
	if which == emoting:
		return
	emoting = clampi(which, 0, EMOTES.size())
	if emoting == 0:
		clip = ""
		return
	var row: Array = EMOTES[emoting - 1]
	clip = row[1]
	pick.visible = false
	player.speed_scale = 1.0
	if row[3] != "":
		player.play(row[3], BLEND)
		player.queue(row[1])
	else:
		player.play(row[1], BLEND)
	emote_until = clock + player.get_animation(row[1]).length - 0.1 if not row[2] else INF

## What the body is doing this frame: `speed` over the ground in metres a second, and how it stands.
## `ahead` and `aside`: how much of that speed is the way they face and to their right (all of it ahead, if
## nobody says).
func pose(delta: float, speed: float, crouching: bool, swimming: bool, in_air: bool, climbing: bool, ahead := INF, aside := 0.0) -> void:
	clock += delta
	_lean(delta, speed, swimming or climbing or in_air)
	if emoting != 0:
		# Until it is done, or they are off somewhere.
		if speed < 0.3 and not in_air and not swimming and not climbing and not crouching and clock < emote_until:
			return
		emote(0)
	var landed := was_in_air and not in_air and not swimming
	var left := in_air and not was_in_air and not swimming and not climbing
	was_in_air = in_air
	air_for = air_for + delta if in_air else 0.0
	if landed:
		# Down: knees give, more the slower they are going (at a run the stride takes it up).
		_play("Jump_Land", 1.6 if speed < 2.0 else 2.6, 0.08)
		busy_until = clock + (0.3 if speed < 2.0 else 0.12)
	if clock < busy_until and not swimming and not in_air and (speed < 2.0 or clip == "Jump_Land"):
		return
	pick.visible = false
	if clip in HASTE:
		clip = "" # done: back to whatever the body is at
	var want := "Idle"
	var blend := BLEND
	if swimming:
		want = "Swim_Fwd" if speed > 0.4 else "Swim_Idle"
		blend = 0.35
	elif climbing:
		want = "climb-wall" # hand over hand up the face
	elif in_air:
		# The spring first (its second half: the crouch before it is over by the time the feet leave), then
		# held in the air. Stepping off a kerb is not a jump: the stride goes on a moment.
		if left and last_rise > 1.5:
			_play("Jump_Start", 2.2, 0.06)
			player.seek(0.55, true)
			busy_until = clock + 0.22
			return
		if clock < busy_until and clip == "Jump_Start":
			return
		if air_for < 0.12 and clip != "Jump_Start" and clip != LEAP and clip != "freefall":
			return
		# In the air as somebody leaping is, arms by them and a leg leading (the library's own "Jump" holds
		# the arms straight out to the sides); after a second of it they are falling, and look it.
		if air_for > 1.1:
			_play("freefall", 1.0, 0.3)
			return
		if clip != LEAP:
			_play(LEAP, 0.3, 0.14)
			player.seek(player.current_animation_length * 0.32, true)
		return
	elif crouching:
		want = "Crouch_Fwd" if speed > 0.25 else "Crouch_Idle"
	else:
		# Each pace is held a little past where it was taken up, so a speed on the line between two does not
		# flick from one to the other.
		var up_run := 4.2 if clip == "Sprint" else 4.8
		var up_jog := 2.0 if clip in ["Jog_Fwd", "Sprint"] else 2.5
		var up_walk := 0.15 if clip != "Idle" else 0.3
		if speed > up_run:
			want = "Sprint"
		elif speed > up_jog:
			want = "Jog_Fwd"
		elif speed > up_walk:
			want = "Walk"
			# Backing off, or stepping aside, at a walk: not the stride ahead played while going another way.
			if ahead != INF and ahead < -absf(aside) * 0.8:
				want = "walk-backwards"
			elif ahead != INF and absf(aside) > absf(ahead) * 1.6:
				want = "strafe-right" if aside > 0.0 else "strafe-left"
		blend = 0.28 if want == "Idle" else 0.2
	var rate := 1.0
	if STRIDE.has(want) and not climbing:
		rate = clampf(speed / float(STRIDE[want]), 0.55, 1.7)
	_play(want, rate, blend)

var last_rise := 0.0   # how fast the body is going up, in metres a second
var last_height := 0.0

## Into a run and out of one the body tips forward and back; round a bend it leans in, the more the faster.
func _lean(delta: float, speed: float, loose: bool) -> void:
	if not is_inside_tree():
		return
	var step := maxf(delta, 0.001)
	var yaw := global_rotation.y
	var turning := wrapf(yaw - last_yaw, -PI, PI) / step
	var quickening := (speed - last_speed) / step
	last_rise = lerpf(last_rise, (global_position.y - last_height) / step, 0.5)
	last_height = global_position.y
	last_yaw = yaw
	last_speed = speed
	var want := Vector2.ZERO
	if not loose and emoting == 0:
		want = Vector2(clampf(quickening * 0.006, -0.06, 0.07), clampf(-turning * speed * 0.008, -0.13, 0.13))
	lean = lean.lerp(want, 1.0 - exp(-step * 7.0))
	if shape != null:
		shape.rotation.x = lean.x
		shape.rotation.z = lean.y

func _play(what: String, rate: float, blend := BLEND) -> void:
	if clip != what:
		clip = what
		player.play(what, blend)
	player.speed_scale = rate
