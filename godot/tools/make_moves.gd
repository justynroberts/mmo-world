extends SceneTree
## Bakes the clips of Quaternius' first Universal Animation Library for the body of the second, which
## `scripts/terrain_figure.gd` stands up (`models/people/README.md`). The two share a skeleton in their Unreal
## files, but the first's is in centimetres under a node of another name: here each clip's tracks are pointed at
## the body's skeleton and its positions put into metres, and the lot saved as one AnimationLibrary.
##
##   godot --headless --path godot --script res://tools/make_moves.gd -- --from res://models/people/AL_Standard.fbx
##
## with the library's `Unreal Engine/AL_Standard.fbx` copied there for the run (25 MB: not kept in the repository).

const OUT := "res://models/people/moves_1.res"

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var from: String = args[args.find("--from") + 1]
	var source: Node = (load(from) as PackedScene).instantiate()
	var player: AnimationPlayer = source.find_child("AnimationPlayer", true, false)
	var bones: Skeleton3D = source.find_child("Skeleton3D", true, false)
	var body: Node = (load("res://models/people/mannequin.glb") as PackedScene).instantiate()
	var theirs: Skeleton3D = body.find_child("Skeleton3D", true, false)
	var at := str(body.get_path_to(theirs))
	# How much bigger the body's bones are than the source's: a hundred, by the thigh.
	var by := theirs.get_bone_rest(theirs.find_bone("calf_l")).origin.length() / bones.get_bone_rest(bones.find_bone("calf_l")).origin.length()
	var made := AnimationLibrary.new()
	for long_name in player.get_animation_list():
		var clip := player.get_animation(long_name).duplicate(true) as Animation
		for t in range(clip.get_track_count() - 1, -1, -1):
			var bone := str(clip.track_get_path(t)).get_slice(":", 1)
			if theirs.find_bone(bone) < 0:
				clip.remove_track(t)
				continue
			clip.track_set_path(t, NodePath(at + ":" + bone))
			if clip.track_get_type(t) == Animation.TYPE_POSITION_3D:
				for k in clip.track_get_key_count(t):
					clip.track_set_key_value(t, k, clip.track_get_key_value(t, k) * by)
		made.add_animation(long_name.get_slice("|", 1) if long_name.contains("|") else long_name, clip)
	var err := ResourceSaver.save(made, OUT, ResourceSaver.FLAG_COMPRESS)
	print("MOVES ", made.get_animation_list().size(), " clips, positions x", by, ", saved ", err == OK)
	quit()
