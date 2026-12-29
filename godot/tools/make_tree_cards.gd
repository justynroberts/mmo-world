extends SceneTree
# Makes the pictures the trees' leaves are cut from, out of Poly Haven's (CC0) scans: colour and cut-out in one
# picture each, the colour spread out under the cut-out's edge so that small sizes of it carry no dark fringe.
#   godot --headless --path godot --script res://tools/make_tree_cards.gd -- --from DIR
# DIR holds jacaranda_tree__leaves_diff.png, fir_tree_01__twig_diff.png and fir_tree_01__twig_alpha.png (the 1k
# files of those models' textures). Writes textures/trees/broadleaf_cards.png and fir_cards.png. The broad leaves
# are four leafy boughs, each made of the scan's three sprays set small along a twig, foot at the bottom of its
# quarter of the picture: so a tree's leaves are small though the pieces it is built from are not.

const SPRAYS := [[Vector2(0.17, 0.238), 1.0, 0.82], [Vector2(0.0, 0.505), 1.0, 0.43], [Vector2(1.0, 0.82), -1.0, 0.75]] # where each stem starts, which way it runs, how long

func _boughs(scan: Image) -> Image:
	var third: Image = scan.duplicate()
	third.resize(341, 341, Image.INTERPOLATE_LANCZOS)
	var half: Image = scan.duplicate()
	half.resize(512, 512, Image.INTERPOLATE_LANCZOS)
	var from := [third, half, third]
	var out := Image.create(1024, 1024, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261229
	for cell in 4:
		var corner := Vector2(cell % 2, cell / 2) * 512.0
		var foot := corner + Vector2(256.0 + rng.randf_range(-20, 20), 506.0)
		var head := corner + Vector2(256.0 + rng.randf_range(-45, 45), 262.0)
		var bow := rng.randf_range(-40.0, 40.0)
		# The sprays, the lowest laid first and darkest, as they would shade one another.
		var n := 15
		for k in n:
			var t := lerpf(0.12, 1.0, float(k) / (n - 1))
			var at := foot.lerp(head, t) + Vector2(bow * sin(t * PI), 0.0)
			var side := 1.0 if k % 2 == 0 else -1.0
			var lean := side * deg_to_rad(lerpf(72.0, 14.0, pow(t, 1.5)) + rng.randf_range(-10, 10)) if k < n - 1 else rng.randf_range(-0.1, 0.1)
			var which := rng.randi() % 3
			_stamp(out, corner, from[which], SPRAYS[which], at, lean, rng.randf_range(0.72, 0.98) * lerpf(1.0, 0.82, absf(t - 0.55) * 2.0), lerpf(0.62, 1.0, float(k) / (n - 1)) * rng.randf_range(0.9, 1.05))
		# The twig they stand on.
		for i in 260:
			var t := i / 259.0
			var at := foot.lerp(head, t) + Vector2(bow * sin(t * PI), 0.0)
			var wide := lerpf(3.2, 1.0, t)
			for dx in range(-3, 4):
				if absf(dx) <= wide:
					out.set_pixel(clampi(int(at.x) + dx, 0, 1023), clampi(int(at.y), 0, 1023), Color(0.2, 0.15, 0.1, 1.0) * Color(1, 1, 1, 1))
	return out

func _stamp(out: Image, corner: Vector2, scan: Image, spray: Array, at: Vector2, lean: float, size: float, light: float) -> void:
	# One spray set down with its stem's start at `at`, leaning `lean` from straight up.
	var w := scan.get_width()
	var start: Vector2 = spray[0] * float(w)
	var run: float = spray[1]
	var long: float = spray[2] * w * size
	var up := Vector2(sin(lean), -cos(lean))
	var across := Vector2(-up.y, up.x)
	var mid := at + up * long * 0.5
	var reach := long * 0.62
	for y in range(maxi(int(mid.y - reach), int(corner.y) + 2), mini(int(mid.y + reach), int(corner.y) + 510)):
		for x in range(maxi(int(mid.x - reach), int(corner.x) + 2), mini(int(mid.x + reach), int(corner.x) + 510)):
			var off := Vector2(x, y) - at
			var along := off.dot(up) / size
			var out_by := off.dot(across) / size
			var sx := int(start.x + along * run)
			var sy := int(start.y + out_by)
			if sx < 0 or sy < 0 or sx >= w or sy >= w or along < -4.0:
				continue
			var c := scan.get_pixel(sx, sy)
			if c.a > 0.5:
				out.set_pixel(x, y, Color(c.r * light, c.g * light, c.b * light, 1.0))


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var from: String = args[args.find("--from") + 1]
	var leaves := Image.load_from_file(from.path_join("jacaranda_tree__leaves_diff.png"))
	leaves.convert(Image.FORMAT_RGBA8)
	_save(_boughs(leaves), "res://textures/trees/broadleaf_cards.png")
	var twigs := Image.load_from_file(from.path_join("fir_tree_01__twig_diff.png"))
	twigs.convert(Image.FORMAT_RGBA8)
	var cut := Image.load_from_file(from.path_join("fir_tree_01__twig_alpha.png"))
	cut.convert(Image.FORMAT_RGBA8)
	for y in twigs.get_height():
		for x in twigs.get_width():
			var c := twigs.get_pixel(x, y)
			c.a = cut.get_pixel(x, y).r
			twigs.set_pixel(x, y, c)
	_save(twigs, "res://textures/trees/fir_cards.png")
	quit()

func _save(picture: Image, to: String) -> void:
	# What is cut away takes the colour of what is nearest it that is not.
	var w := picture.get_width()
	var h := picture.get_height()
	var mean := Color(0, 0, 0, 0)
	var n := 0
	for y in h:
		for x in w:
			var c := picture.get_pixel(x, y)
			if c.a > 0.5:
				mean += c
				n += 1
	mean /= maxf(n, 1)
	var small: Image = picture.duplicate()
	for step in 5:
		small.resize(maxi(small.get_width() / 2, 1), maxi(small.get_height() / 2, 1), Image.INTERPOLATE_BILINEAR)
	for y in h:
		for x in w:
			var c := picture.get_pixel(x, y)
			if c.a < 0.02:
				var near: Color = small.get_pixel(x * small.get_width() / w, y * small.get_height() / h)
				var fill: Color = Color(near.r, near.g, near.b) / near.a if near.a > 0.08 else mean
				picture.set_pixel(x, y, Color(fill.r, fill.g, fill.b, 0.0))
	picture.save_png(to)
	print("wrote ", to, ": ", n * 100 / (w * h), "% leaf")
