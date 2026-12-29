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


# ---- boughs of whole leaves ----

const CELL := 1024
# The two single leaves of ambientCG's LeafSet005 at 1K: the box each lies in, and its stalk's foot and its tip.
const LEAVES := [[Rect2(448, 40, 250, 380), Vector2(586, 404), Vector2(566, 52)], [Rect2(764, 28, 250, 410), Vector2(893, 428), Vector2(906, 40)]]
const LEAF_LONG := 128.0 # dots from stalk to tip as set down, before each leaf's own size

func _leafy_boughs(colour: Image, cut: Image) -> Image:
	# Four boughs, each a twig with lesser twigs off it either side and leaves all along those: every leaf whole
	# and apart from the next, so that a crown seen from a way off is still leaves and not a smear of green.
	var small: Array[Image] = []
	var feet: Array[Vector2] = []
	var ups: Array[Vector2] = []
	for leaf in LEAVES:
		var box: Rect2 = leaf[0]
		var one := Image.create(int(box.size.x), int(box.size.y), false, Image.FORMAT_RGBA8)
		for y in one.get_height():
			for x in one.get_width():
				var c := colour.get_pixel(int(box.position.x) + x, int(box.position.y) + y)
				var a := smoothstep(0.35, 0.65, cut.get_pixel(int(box.position.x) + x, int(box.position.y) + y).r)
				one.set_pixel(x, y, Color(c.r * a, c.g * a, c.b * a, a))
		var long: float = (leaf[2] - leaf[1]).length()
		var by := LEAF_LONG / long
		one.resize(maxi(int(one.get_width() * by), 1), maxi(int(one.get_height() * by), 1), Image.INTERPOLATE_LANCZOS)
		small.append(one)
		feet.append((leaf[1] - box.position) * by)
		ups.append((leaf[2] - leaf[1]).normalized())
	var out := Image.create(CELL * 2, CELL * 2, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261230
	for cell in 4:
		var corner := Vector2(cell % 2, cell / 2) * float(CELL)
		var foot := corner + Vector2(CELL * 0.5 + rng.randf_range(-40, 40), CELL - 10.0)
		var head := corner + Vector2(CELL * 0.5 + rng.randf_range(-90, 90), CELL * 0.27)
		var bow := rng.randf_range(-80.0, 80.0)
		var set_down := [] # [light, which, at, way, size, hue]
		var twigs := []    # [from, to, thick]
		var main := func(t: float) -> Vector2: return foot.lerp(head, t) + Vector2(bow * sin(t * PI), 0.0)
		twigs.append([main.call(0.0), main.call(0.34), 6.0])
		twigs.append([main.call(0.34), main.call(0.67), 4.5])
		twigs.append([main.call(0.67), main.call(1.0), 3.0])
		var n := 9
		for k in n + 1:
			var last := k == n
			var t := 1.0 if last else lerpf(0.14, 0.9, float(k) / (n - 1))
			var from: Vector2 = main.call(t)
			var up: Vector2 = (main.call(minf(t + 0.05, 1.0)) - main.call(t - 0.05)).normalized()
			var side := 1.0 if k % 2 == 0 else -1.0
			var lean := 0.0 if last else side * deg_to_rad(lerpf(66.0, 34.0, t) + rng.randf_range(-9, 9))
			var way := up.rotated(lean)
			var long := 150.0 if last else lerpf(430.0, 190.0, pow(t, 1.3)) * rng.randf_range(0.82, 1.05)
			# Not out of its quarter of the picture.
			for dim in 2:
				if absf(way[dim]) > 0.01:
					var wall := (corner[dim] + (CELL - 60.0 if way[dim] > 0.0 else 60.0) - from[dim]) / way[dim]
					long = minf(long, maxf(wall, 40.0))
			var droop := side * rng.randf_range(0.05, 0.3)
			var to := from + way.rotated(droop * 0.5) * long
			twigs.append([from, to, 2.4])
			var each := 43.0
			var many := maxi(int(long / each), 1)
			for i in many + 1:
				var s := (i + 0.5) / (many + 0.5)
				var at := from.lerp(to, minf(s, 1.0)) + way.orthogonal() * droop * sin(s * PI) * 14.0
				var tip := i == many
				var hand := 1.0 if i % 2 == 0 else -1.0
				var turn := 0.0 if tip else hand * deg_to_rad(rng.randf_range(38.0, 64.0))
				var depth := rng.randf()
				set_down.append([lerpf(0.6, 1.06, depth) * lerpf(0.9, 1.0, t), rng.randi() % small.size(), at, way.rotated(turn + rng.randf_range(-0.14, 0.14)), rng.randf_range(0.78, 1.14) * lerpf(1.0, 0.86, s), rng.randf()])
		# The twigs under the leaves, then the leaves, those most in the light last and so on top.
		for twig in twigs:
			_line(out, twig[0], twig[1], twig[2])
		set_down.sort_custom(func(a, b): return a[0] < b[0])
		for leaf in set_down:
			var which: int = leaf[1]
			_leaf(out, corner, small[which], feet[which], ups[which], leaf[2], leaf[3], leaf[4], leaf[0], leaf[5])
	return out

func _line(out: Image, from: Vector2, to: Vector2, thick: float) -> void:
	var steps := int(from.distance_to(to)) + 1
	for i in steps + 1:
		var at := from.lerp(to, float(i) / steps)
		var r := int(ceilf(thick * 0.5))
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if Vector2(dx, dy).length() <= thick * 0.5 + 0.3:
					var x := int(at.x) + dx
					var y := int(at.y) + dy
					if x >= 0 and y >= 0 and x < out.get_width() and y < out.get_height():
						out.set_pixel(x, y, Color(0.2, 0.15, 0.1, 1.0))

func _leaf(out: Image, corner: Vector2, scan: Image, foot: Vector2, scan_up: Vector2, at: Vector2, way: Vector2, size: float, light: float, hue: float, box := Vector2(CELL, CELL), long := LEAF_LONG) -> void:
	# One leaf set down with its stalk's foot at `at`, pointing `way`.
	var turn := way.angle() - scan_up.angle()
	var reach := long * size * 1.15
	var mid := at + way * long * size * 0.5
	var w := scan.get_width()
	var h := scan.get_height()
	var warm := Color(lerpf(0.94, 1.16, hue), lerpf(0.97, 1.05, hue), lerpf(1.04, 0.84, hue))
	for y in range(maxi(int(mid.y - reach), int(corner.y) + 2), mini(int(mid.y + reach), int(corner.y + box.y) - 2)):
		for x in range(maxi(int(mid.x - reach), int(corner.x) + 2), mini(int(mid.x + reach), int(corner.x + box.x) - 2)):
			var from := (Vector2(x, y) - at).rotated(-turn) / size + foot
			var fx := int(floorf(from.x))
			var fy := int(floorf(from.y))
			if fx < 0 or fy < 0 or fx >= w - 1 or fy >= h - 1:
				continue
			var u := from.x - fx
			var v := from.y - fy
			var c: Color = scan.get_pixel(fx, fy).lerp(scan.get_pixel(fx + 1, fy), u).lerp(scan.get_pixel(fx, fy + 1).lerp(scan.get_pixel(fx + 1, fy + 1), u), v)
			if c.a < 0.03:
				continue
			var under := out.get_pixel(x, y)
			var over := Color(c.r / c.a * light * warm.r, c.g / c.a * light * warm.g, c.b / c.a * light * warm.b)
			var keep := under.a * (1.0 - c.a)
			var a := c.a + keep
			out.set_pixel(x, y, Color((over.r * c.a + under.r * keep) / a, (over.g * c.a + under.g * keep) / a, (over.b * c.a + under.b * keep) / a, a))

# ---- fir boughs ----

# Where the four twigs lie in the scan (`TerrainTrees.TWIGS`), as shares of the picture.
const TWIG_BOXES := [Rect2(0.19, 0.04, 0.24, 0.275), Rect2(0.65, 0.04, 0.29, 0.33), Rect2(0.31, 0.40, 0.335, 0.38), Rect2(0.635, 0.455, 0.32, 0.38)]

func _fir_boughs(scan: Image) -> Image:
	# The scan's twigs are thin sprigs, and a fir built of them was a pole with wisps on it. Each is made a bough:
	# itself, with a dozen smaller copies of itself set out either side of its stem and one at its tip. Each stays
	# in its own part of the picture, foot at the bottom, so the trees are built as before.
	var w := scan.get_width()
	var out: Image = scan.duplicate()
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261231
	for box: Rect2 in TWIG_BOXES:
		var corner := (box.position * w).floor()
		var size := (box.size * w).floor()
		var twig := Image.create(int(size.x), int(size.y), false, Image.FORMAT_RGBA8)
		for y in int(size.y):
			for x in int(size.x):
				var c := scan.get_pixel(int(corner.x) + x, int(corner.y) + y)
				twig.set_pixel(x, y, Color(c.r * c.a, c.g * c.a, c.b * c.a, c.a))
				out.set_pixel(int(corner.x) + x, int(corner.y) + y, Color(c.r * 0.72, c.g * 0.72, c.b * 0.72, c.a)) # the first, underneath and darkest
		var foot := Vector2(size.x * 0.5, size.y - 2.0)
		var n := 13
		for k in n:
			var t := lerpf(0.1, 0.86, float(k) / (n - 1))
			var side := 1.0 if k % 2 == 0 else -1.0
			var at := corner + Vector2(size.x * 0.5, size.y * (1.0 - t))
			var lean := side * deg_to_rad(lerpf(68.0, 40.0, t) + rng.randf_range(-8, 8))
			var small := lerpf(0.56, 0.34, t) * rng.randf_range(0.9, 1.1)
			_leaf(out, corner, twig, foot, Vector2.UP, at, Vector2.UP.rotated(lean), small, lerpf(0.8, 1.05, rng.randf()), 0.35, size, size.y)
		_leaf(out, corner, twig, foot, Vector2.UP, corner + Vector2(size.x * 0.5, size.y * 0.42), Vector2.UP, 0.55, 1.0, 0.35, size, size.y)
	return out

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if "--firs" in args:
		# From the scan kept beside this tool (the fir twigs as `--from` first made them).
		var scan := Image.load_from_file(ProjectSettings.globalize_path("res://tools/src/fir_twigs_scan.png"))
		scan.convert(Image.FORMAT_RGBA8)
		_save(_fir_boughs(scan), "res://textures/trees/fir_cards.png")
	if "--leaves" in args:
		# DIR holds LeafSet005_1K-JPG_Color.jpg and LeafSet005_1K-JPG_Opacity.jpg (ambientCG, CC0).
		var dir: String = args[args.find("--leaves") + 1]
		var colour := Image.load_from_file(dir.path_join("LeafSet005_1K-JPG_Color.jpg"))
		colour.convert(Image.FORMAT_RGBA8)
		var cut := Image.load_from_file(dir.path_join("LeafSet005_1K-JPG_Opacity.jpg"))
		cut.convert(Image.FORMAT_RGBA8)
		_save(_leafy_boughs(colour, cut), "res://textures/trees/broadleaf_cards.png")
	if not "--from" in args:
		quit()
		return
	var from: String = args[args.find("--from") + 1]
	if not "--leaves" in args:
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
	for step in (5 if w <= 1024 else 6):
		small.resize(maxi(small.get_width() / 2, 1), maxi(small.get_height() / 2, 1), Image.INTERPOLATE_BILINEAR)
	for y in h:
		for x in w:
			var c := picture.get_pixel(x, y)
			if c.a < 0.02:
				var near: Color = small.get_pixel(x * small.get_width() / w, y * small.get_height() / h)
				var fill: Color = Color(near.r, near.g, near.b) / near.a if near.a > 0.08 else mean
				picture.set_pixel(x, y, Color(fill.r, fill.g, fill.b, 0.0))
	picture.save_png(to)
	print("wrote ", to, ": ", n * 100 / (w * h), "% leaf, of colour ", mean)
