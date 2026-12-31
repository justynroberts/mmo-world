extends SceneTree
## Bakes clips of Mesh2Motion's human animations (github.com/Mesh2Motion/mesh2motion-app, CC0: its
## `static/assets/human/animations`, one clip a file) for the body `scripts/terrain_figure.gd` stands up, as
## `make_moves.gd` does the first library's: each clip's tracks pointed at the mannequin's skeleton, positions in
## its measure, the lot saved as one AnimationLibrary. Their skeleton has the mannequin's bones by name. The files
## are packed (EXT_meshopt_compression), which Godot does not read: unpack them first (gltf-transform's NodeIO
## with meshoptimizer's decoder, the extension disposed, written out again).
##
##   godot --headless --path godot --script res://tools/make_moves_2.gd -- --from DIR
##
## Only `WANTED` is taken (the rest is fighting, or what the first two libraries already have).

const OUT := "res://models/people/moves_2.res"
const WANTED := ["greeting", "clapping", "cheer-one-arms", "cheer-two-arms", "victory", "victory-fist-pump", "bow", "salute",
	"head-nod", "reject", "insult", "angry", "confused", "dizzy", "shiver", "pray", "meditate", "singing", "knock", "dab",
	"help-one-arm", "help-two-arms", "sit-ground-idle", "sit-ground-crying", "kneel", "tired-kneeling", "sleeping",
	"dance-simple", "dance-arm-pump", "dance-body-roll", "dance-charleston", "dance-reach-hip", "moonwalk",
	"guitar-playing", "drumming", "jumping-jacks", "pushup", "burpee", "backflip", "idle-listening", "idle-shakeoff",
	"tired-hunched", "idle-hurt", "sitting-writing", "golf-drive", "zombie-yell", "tumbling",
	"shovel-dig", "mining", "chop-wood", "hammering", "pick-up", "open-door", "rope-pull", "fishing-cast", "fishing-reel",
	"fishing-catch", "throw-ball", "climb-wall", "climb-ladder", "ladder-idle", "ledge-climb-up", "crawl",
	"walk-backwards", "strafe-left", "strafe-right", "walk-injured", "drunk-walk", "walk-cautious", "walk-happy",
	"jump-running", "freefall", "land-three-point", "turn-left-90", "turn-right-90"]

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var from: String = args[args.find("--from") + 1]
	var body: Node = (load("res://models/people/mannequin.glb") as PackedScene).instantiate()
	var theirs: Skeleton3D = body.find_child("Skeleton3D", true, false)
	var at := str(body.get_path_to(theirs))
	var made := AnimationLibrary.new()
	var by := 1.0
	var worst := 0.0
	for want: String in WANTED:
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(from.path_join(want + ".glb"), state) != OK:
			print("MISSING ", want)
			continue
		var source := doc.generate_scene(state)
		var player: AnimationPlayer = source.find_child("AnimationPlayer", true, false)
		var bones: Skeleton3D = source.find_child("Skeleton3D", true, false)
		if made.get_animation_list().is_empty():
			by = theirs.get_bone_rest(theirs.find_bone("calf_l")).origin.length() / bones.get_bone_rest(bones.find_bone("calf_l")).origin.length()
			# How far their bones at rest are turned from the mannequin's: nothing, if a clip can be carried as it is.
			for b in bones.get_bone_count():
				var mine := theirs.find_bone(bones.get_bone_name(b))
				if mine >= 0:
					worst = maxf(worst, bones.get_bone_rest(b).basis.get_rotation_quaternion().angle_to(theirs.get_bone_rest(mine).basis.get_rotation_quaternion()))
		var names := player.get_animation_list()
		var was := player.get_animation(names[names.size() - 1])
		# Their bones lie a little otherwise at rest than the mannequin's (the shoulders, the top of the back, the
		# fingers), so a clip is not carried over turn for turn: thirty times a second, each bone of theirs is
		# stood as the clip has it, and the mannequin's bone turned from its own rest as far as theirs is from its.
		var track_of := {}
		for t in was.get_track_count():
			track_of[[str(was.track_get_path(t)).get_slice(":", 1), was.track_get_type(t)]] = t
		var clip := Animation.new()
		clip.length = was.length
		var turns := {} # the mannequin's bone -> its track
		var pairs: Array = [] # [their bone, the mannequin's]
		for b in bones.get_bone_count():
			var mine := theirs.find_bone(bones.get_bone_name(b))
			if mine < 0 or bones.get_bone_name(b).contains("leaf"):
				continue
			pairs.append([b, mine])
			turns[mine] = clip.add_track(Animation.TYPE_ROTATION_3D)
			clip.track_set_path(turns[mine], NodePath(at + ":" + bones.get_bone_name(b)))
		var hips := clip.add_track(Animation.TYPE_POSITION_3D)
		clip.track_set_path(hips, NodePath(at + ":pelvis"))
		var pelvis := bones.find_bone("pelvis")
		var steps := int(ceil(was.length * 30.0))
		for step in steps + 1:
			var when := minf(step / 30.0, was.length)
			var stands := {} # each of their bones, as it lies in the body's space
			for b in bones.get_bone_count():
				var local := bones.get_bone_rest(b).basis.get_rotation_quaternion()
				var t: int = track_of.get([bones.get_bone_name(b), Animation.TYPE_ROTATION_3D], -1)
				if t >= 0:
					local = was.rotation_track_interpolate(t, when)
				var parent := bones.get_bone_parent(b)
				stands[b] = (stands[parent] * local) if parent >= 0 else local
			var mine_stands := {}
			for pair: Array in pairs:
				var b: int = pair[0]
				var mine: int = pair[1]
				var now: Quaternion = stands[b] * bones.get_bone_global_rest(b).basis.get_rotation_quaternion().inverse() * theirs.get_bone_global_rest(mine).basis.get_rotation_quaternion()
				mine_stands[mine] = now
				var parent := theirs.get_bone_parent(mine)
				var under: Quaternion = mine_stands[parent] if mine_stands.has(parent) else (theirs.get_bone_global_rest(parent).basis.get_rotation_quaternion() if parent >= 0 else Quaternion.IDENTITY)
				clip.rotation_track_insert_key(turns[mine], when, (under.inverse() * now).normalized())
			var t: int = track_of.get(["pelvis", Animation.TYPE_POSITION_3D], -1)
			var gone: Vector3 = (was.position_track_interpolate(t, when) if t >= 0 else bones.get_bone_rest(pelvis).origin) - bones.get_bone_rest(pelvis).origin
			clip.position_track_insert_key(hips, when, theirs.get_bone_rest(theirs.find_bone("pelvis")).origin + gone * by)
		made.add_animation(want, clip)
		print("CLIP %s %.1fs (was called %s)" % [want, clip.length, names])
		source.free()
	var err := ResourceSaver.save(made, OUT, ResourceSaver.FLAG_COMPRESS)
	print("MOVES ", made.get_animation_list().size(), " clips, positions x", by, ", rests apart by at most ", worst, " rad, saved ", err == OK)
	quit()
