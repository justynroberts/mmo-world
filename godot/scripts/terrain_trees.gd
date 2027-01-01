class_name TerrainTrees
extends Node3D
# The country's trees. Where each stands is the land's own (`TerrainWorld.stream` gives a column's trees with its
# ground), so every machine has the same woods; what a tree looks like is grown here, a few shapes of each kind,
# turned and sized tree by tree. Whole trees stand near and plain ones beyond, drawn in batches by tile of
# columns. A tree can be aimed at (`struck`) and felled (`fell`): it comes down, and a stump is left. `felled` is
# all that has to be kept of it.

signal landed(at: Vector3, size: float)

const TILE := 2                  # columns each way in one batch
const NEAR := 48.0               # whole trees nearer than this, plain ones beyond
const MID := 112.0               # plain ones to here, and plainer beyond: far fewer sprays, each bigger
const SHADE_NEAR := 56.0         # a tree's shadow is thrown by many flakes this near, by a few big ones beyond
const SHADE_FAR := 190.0         # and by nothing past where the sun's shadows end (150, and half a batch across)
const MARGIN := 8.0
const BROAD := 0
const FIR := 1
const SHAPES := [3, 2]           # how many shapes of each kind are grown
const GRAND := 1.7               # a great broad-leaved tree is grown this much bigger, with more leaves and not bigger ones,
const GRAND_FROM := 1.12         # and stands for any tree of at least this size (drawn that much smaller to fit)
const GRAND_SHAPES := 2
const TALL := [10.5, 15.0]       # how tall a tree of size 1 is
const GIRTH := [0.30, 0.24]      # half the width of its trunk at the foot
const WOOD := [9.0, 11.0]        # what a tree of size 1 gives when felled
# The leafy boughs in broadleaf_cards.png and the twigs in fir_cards.png, each with its foot at the bottom of its
# part of the picture (`tools/make_tree_cards.gd` makes both).
const BOUGHS := [Rect2(0.004, 0.004, 0.492, 0.492), Rect2(0.504, 0.004, 0.492, 0.492), Rect2(0.004, 0.504, 0.492, 0.492), Rect2(0.504, 0.504, 0.492, 0.492)]
const TWIGS := [Rect2(0.19, 0.04, 0.24, 0.275), Rect2(0.65, 0.04, 0.29, 0.33), Rect2(0.31, 0.40, 0.335, 0.38), Rect2(0.635, 0.455, 0.32, 0.38)]

var chunk := 16.0
var columns := {}                # column (Vector2i) -> {"at", "more", "ids"} as the extension gave them
var tiles := {}                  # tile (Vector2i) -> the nodes that draw it
var dirty := {}                  # tiles to draw again
var felled_at := {}              # and when it came down, by the world's clock, alone: it grows again (`regrow`)
var felled := {}                 # a tree's own number -> 1 if a stump is left, 2 if it went roots and all
var falling: Array = []
var grown := 1.0                 # how much bigger than life the shape being grown is
var whole: Array = [[], []]      # kind -> its shapes, each an ArrayMesh of bark and leaves
var plain: Array = []            # kind -> the tree seen from far off
var plainer: Array = []          # kind -> and from further still
var stumps: Array = []           # kind -> what is left of one
var shades: Array = []           # kind -> what throws its shadow: plain flakes, far cheaper than leaves cut from pictures
var shades_far: Array = []       # kind -> the same from where the shadow is too coarse to show its gaps
var standing := 0                # trees drawn, to report
var changed := 0                 # goes up whenever the trees that stand have changed (the canopy map watches it)

class Part:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	var tan := PackedFloat32Array()
	var idx := PackedInt32Array()

	func arrays(tangents: bool) -> Array:
		var a := []
		a.resize(Mesh.ARRAY_MAX)
		a[Mesh.ARRAY_VERTEX] = v
		a[Mesh.ARRAY_NORMAL] = n
		a[Mesh.ARRAY_TEX_UV] = uv
		a[Mesh.ARRAY_COLOR] = col
		if tangents:
			a[Mesh.ARRAY_TANGENT] = tan
		a[Mesh.ARRAY_INDEX] = idx
		return a

func _init() -> void:
	var barks := [_bark("furrowed_bark", Vector3(0.36, 0.37, 0.41)), _bark("pine_bark", Vector3(0.5, 0.47, 0.45))]
	var leaves := []
	var far_leaves := []
	for far in [false, true]:
		(far_leaves if far else leaves).append_array([
			_leaves(far, "res://textures/trees/broadleaf_cards.png", Vector3(0.56, 0.50, 0.30), Vector3(0.55, 0.7, 0.2), Vector3(0.075, 0.058, 0.044), 0.05),
			_leaves(far, "res://textures/trees/fir_cards.png", Vector3(0.42, 0.56, 0.44), Vector3(0.3, 0.42, 0.16), Vector3(0.06, 0.045, 0.034), 0.025)])
	for kind in 2:
		for shape in SHAPES[kind]:
			var rng := RandomNumberGenerator.new()
			rng.seed = 7919 * (kind + 1) + shape * 104729
			var bark := Part.new()
			var leaf := Part.new()
			if kind == BROAD:
				_grow_broad(rng, bark, leaf, 1.0)
			else:
				_grow_fir(rng, bark, leaf)
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bark.arrays(true))
			mesh.surface_set_material(0, barks[kind])
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, leaf.arrays(false))
			mesh.surface_set_material(1, leaves[kind])
			whole[kind].append(mesh)
		if kind == BROAD:
			for shape in GRAND_SHAPES:
				var rng := RandomNumberGenerator.new()
				rng.seed = 15485863 + shape * 104729
				var bark := Part.new()
				var leaf := Part.new()
				_grow_broad(rng, bark, leaf, GRAND)
				var mesh := ArrayMesh.new()
				mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bark.arrays(true))
				mesh.surface_set_material(0, barks[kind])
				mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, leaf.arrays(false))
				mesh.surface_set_material(1, leaves[kind])
				whole[kind].append(mesh)
		var far := Part.new()
		var rng := RandomNumberGenerator.new()
		rng.seed = 31337 + kind
		var further := Part.new()
		if kind == BROAD:
			_plain_broad(rng, far, 30, 1.0)
			_plain_broad(rng, further, 11, 1.38)
		else:
			_plain_fir(rng, far, 12, 5, 1.0)
			_plain_fir(rng, further, 8, 4, 1.3)
		for pair: Array in [[far, plain], [further, plainer]]:
			var far_mesh := ArrayMesh.new()
			far_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, pair[0].arrays(false))
			far_mesh.surface_set_material(0, far_leaves[kind])
			pair[1].append(far_mesh)
		var dark := ShaderMaterial.new()
		dark.shader = load("res://scripts/terrain_tree_shade.gdshader")
		for pair: Array in [[180, 1.0, shades], [40, 2.1, shades_far]]:
			var shade := Part.new()
			_flakes(rng, shade, kind, pair[0], pair[1])
			var shade_mesh := ArrayMesh.new()
			shade_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, shade.arrays(false))
			shade_mesh.surface_set_material(0, dark)
			pair[2].append(shade_mesh)
		var stump := Part.new()
		var g: float = GIRTH[kind]
		_tube(stump, [Vector3(0, -0.6, 0), Vector3(0, 0.1, 0), Vector3(0, 0.5, 0)], [g * 1.7, g * 1.32, g * 1.12], 9)
		_cap(stump, Vector3(0, 0.5, 0), g * 1.12, 9)
		var stump_mesh := ArrayMesh.new()
		stump_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, stump.arrays(true))
		stump_mesh.surface_set_material(0, barks[kind])
		stumps.append(stump_mesh)

func _bark(name: String, tint: Vector3) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://scripts/terrain_tree_bark.gdshader")
	m.set_shader_parameter("colour", load("res://textures/trees/%s_colour.jpg" % name))
	m.set_shader_parameter("bumps", load("res://textures/trees/%s_normal.jpg" % name))
	m.set_shader_parameter("rough", load("res://textures/trees/%s_rough.jpg" % name))
	m.set_shader_parameter("tint", tint)
	return m

func _leaves(far: bool, cards: String, tint: Vector3, through: Vector3, bark: Vector3, flutter: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://scripts/terrain_tree_leaves_far.gdshader" if far else "res://scripts/terrain_tree_leaves.gdshader")
	m.set_shader_parameter("cards", load(cards))
	m.set_shader_parameter("richer", 1.1 if "broadleaf" in cards else 1.45) # the broad leaves' scan is green enough
	m.set_shader_parameter("tint", tint)
	m.set_shader_parameter("through", through)
	m.set_shader_parameter("bark", bark)
	m.set_shader_parameter("flutter", flutter)
	return m

# ---- growing a tree ----

func _tube(p: Part, pts: Array, radii: Array, sides: int) -> void:
	# A bough: rings round a bent line, the bark wrapped round and run along it.
	var first := p.v.size()
	var side := Vector3.ZERO
	var run := 0.0
	var wraps := maxf(roundf(float(radii[0]) * TAU / 0.9), 1.0)
	for i in pts.size():
		var d: Vector3 = (pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]).normalized()
		if i == 0:
			side = d.cross(Vector3.RIGHT if absf(d.x) < 0.9 else Vector3.FORWARD).normalized()
		else:
			side = (side - d * side.dot(d)).normalized()
			run += (pts[i] - pts[i - 1]).length()
		var other := d.cross(side)
		for k in sides + 1:
			var a := TAU * k / sides
			var out := side * cos(a) + other * sin(a)
			p.v.append(pts[i] + out * float(radii[i]))
			p.n.append(out)
			p.uv.append(Vector2(float(k) / sides * wraps, run / 0.9))
			p.col.append(Color(1, 1, 1, 0))
			var t := other * cos(a) - side * sin(a)
			p.tan.append_array([t.x, t.y, t.z, 1.0])
	for i in pts.size() - 1:
		for k in sides:
			var a := first + i * (sides + 1) + k
			var b := a + sides + 1
			p.idx.append_array([a, b, a + 1, a + 1, b, b + 1])

func _cap(p: Part, at: Vector3, r: float, sides: int) -> void:
	# The cut top of a stump.
	var first := p.v.size()
	for k in sides + 2:
		var a := TAU * (k - 1) / sides
		var out := Vector3(0, 0, -1) * cos(a) + Vector3(-1, 0, 0) * sin(a)
		p.v.append(at + (out * r if k > 0 else Vector3.ZERO))
		p.n.append(Vector3.UP)
		p.uv.append(Vector2(cos(a), sin(a)) if k > 0 else Vector2.ZERO)
		p.col.append(Color(1, 1, 1, 1))
		p.tan.append_array([1.0, 0.0, 0.0, 1.0])
	for k in sides:
		p.idx.append_array([first, first + k + 2, first + k + 1])

func _card(p: Part, base: Vector3, along: Vector3, across: Vector3, length: float, width: float, rect: Rect2, upright: bool, flip: bool, heart: Vector3, phase: float, shade: Vector2, fold := 0.0) -> void:
	# A spray of leaves: a picture stood on a stem. `upright` pictures have their foot at the bottom, the others
	# at the left (or the right, flipped). Lit as part of a round crown about `heart`, not as the flat thing it is.
	var first := p.v.size()
	var tip := base + along * length
	var flat := along.cross(across).normalized()
	var mid := (base + tip) * 0.5
	if flat.dot(mid - heart) < 0.0:
		flat = -flat
	var soft := (flat * 0.4 + (mid - heart).normalized() * 0.6 + Vector3.UP * 0.25).normalized()
	var half := across * width * 0.5
	var sag := -flat * width * 0.5 * fold
	var corners := [[base - half + sag, 0.0, 0.0], [base + half + sag, 0.0, 1.0], [tip - half + sag, 1.0, 0.0], [tip + half + sag, 1.0, 1.0]]
	if fold > 0.0:
		corners.append([base, 0.0, 0.5])
		corners.append([tip, 1.0, 0.5])
	for c in corners:
		var s: float = c[1]
		var t: float = c[2]
		p.v.append(c[0])
		p.n.append(soft)
		if upright:
			p.uv.append(Vector2(rect.position.x + rect.size.x * t, rect.end.y - rect.size.y * s))
		else:
			p.uv.append(Vector2(rect.end.x - rect.size.x * s if flip else rect.position.x + rect.size.x * s, rect.position.y + rect.size.y * t))
		p.col.append(Color(s, phase, lerpf(shade.x, shade.y, s), 1.0))
	if fold > 0.0:
		p.idx.append_array([first, first + 2, first + 4, first + 4, first + 2, first + 5, first + 4, first + 5, first + 1, first + 1, first + 5, first + 3])
	else:
		p.idx.append_array([first, first + 2, first + 1, first + 1, first + 2, first + 3])

func _aside(rng: RandomNumberGenerator, dir: Vector3, by: float) -> Vector3:
	# A direction turned away from another by some angle, any way round.
	var side := dir.cross(Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT).normalized()
	side = side.rotated(dir, rng.randf() * TAU)
	return (dir * cos(by) + side * sin(by)).normalized()

func _grow_broad(rng: RandomNumberGenerator, bark: Part, leaf: Part, grand: float) -> void:
	grown = grand
	var tall: float = TALL[BROAD] * grand
	var g: float = GIRTH[BROAD] * grand * (1.2 if grand > 1.0 else 1.0)
	var heart := Vector3(0, tall * 0.68, 0)
	var top := tall * rng.randf_range(0.6, 0.7)
	var fork := tall * rng.randf_range(0.24, 0.34)
	# The trunk: flared at the root, wandering a little, thinning to where the leader takes over.
	var ys := [-0.6, 0.1, 0.55]
	for i in 6:
		ys.append(lerpf(1.3, top, i / 5.0))
	var pts := []
	var radii := []
	var bend := rng.randf() * TAU
	for y: float in ys:
		var t := clampf(y / top, 0.0, 1.0)
		pts.append(Vector3(sin(t * 4.3 + bend), 0.0, cos(t * 3.1 + bend * 1.7)) * 0.22 * t + Vector3(0, y, 0))
		radii.append(g * lerpf(1.0, 0.3, pow(t, 0.9)) * (1.7 if y < 0.0 else (1.32 if y < 0.2 else (1.1 if y < 0.6 else 1.0))))
	_tube(bark, pts, radii, 8)
	# Limbs off it, round and round, the low ones long and level, the high ones short and steep.
	var limbs := rng.randi_range(5, 6) if grand <= 1.0 else rng.randi_range(8, 10)
	var turn := rng.randf() * TAU
	for i in limbs:
		var up := float(i) / (limbs - 1)
		var h := lerpf(fork, top, up)
		var at := _on(pts, h)
		turn += 2.4 + rng.randf_range(-0.4, 0.4)
		var tilt := lerpf(1.2, 0.35, up) + rng.randf_range(-0.12, 0.12)
		var dir := Vector3(cos(turn) * sin(tilt), cos(tilt), sin(turn) * sin(tilt))
		var length := tall * lerpf(0.4, 0.27, up) * rng.randf_range(0.85, 1.15)
		_bough(rng, bark, leaf, at, dir, length, g * lerpf(0.5, 0.28, up), 1, heart)

func _on(pts: Array, h: float) -> Vector3:
	for i in range(1, pts.size()):
		if pts[i].y >= h:
			return pts[i - 1].lerp(pts[i], clampf((h - pts[i - 1].y) / maxf(pts[i].y - pts[i - 1].y, 0.001), 0.0, 1.0))
	return pts[pts.size() - 1]

func _bough(rng: RandomNumberGenerator, bark: Part, leaf: Part, from: Vector3, dir: Vector3, length: float, r: float, depth: int, heart: Vector3) -> void:
	var steps := 4 if depth == 1 else 3
	var pts := [from]
	var radii := [r]
	var way := dir
	for i in steps:
		# Boughs reach for the light and never run quite straight.
		way = (way + Vector3.UP * 0.13 + Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * 0.2).normalized()
		pts.append(pts[i] + way * length / steps)
		radii.append(r * lerpf(1.0, 0.22, float(i + 1) / steps))
	_tube(bark, pts, radii, 5 if depth == 1 else 3)
	var shade := Vector2(clampf((from.distance_to(heart) / (TALL[BROAD] * grown * 0.3)) - 0.25, 0.0, 1.0), 1.0)
	if depth == 1:
		# Three or four lesser boughs off each limb, and it goes on as one itself.
		var n := rng.randi_range(3, 4) if grown <= 1.0 else rng.randi_range(5, 6)
		for k in n:
			var t := lerpf(0.35, 0.95, float(k) / (n - 1))
			var at := _along(pts, t)
			_bough(rng, bark, leaf, at, _aside(rng, _way(pts, t), rng.randf_range(0.55, 0.95)), length * rng.randf_range(0.5, 0.68), r * lerpf(0.55, 0.3, t), 2, heart)
		_bough(rng, bark, leaf, pts[steps], way, length * 0.45, r * 0.25, 2, heart)
		# And leaves on the limb itself, out past where it is bare.
		var on_limb := 3 if grown <= 1.0 else 5
		for k in on_limb:
			var t := lerpf(0.45, 0.9, k / float(on_limb - 1))
			var out := (_aside(rng, _way(pts, t), rng.randf_range(0.6, 1.2)) + Vector3.DOWN * 0.1).normalized()
			var long := rng.randf_range(1.8, 2.4)
			_card(leaf, _along(pts, t), out, out.cross(Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.4, 0.4), rng.randf_range(-1, 1))).normalized(), long, long * 0.95, BOUGHS[rng.randi() % 4], true, false, heart, rng.randf(), Vector2(shade.x * 0.7, 0.85), 0.22)
	else:
		# Twigs too thin to see, each a spray of leaves, all along it and a fan at its end.
		var n := 8 if grown <= 1.0 else 12
		for k in n:
			var t := lerpf(0.12, 1.0, float(k) / (n - 1))
			var at := _along(pts, t)
			var out := _aside(rng, _way(pts, t), rng.randf_range(0.5, 1.1) if k < n - 1 else 0.15)
			out = (out + Vector3.DOWN * 0.12).normalized()
			var long := rng.randf_range(1.9, 2.7)
			var across := out.cross(Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.4, 0.4), rng.randf_range(-1, 1))).normalized()
			_card(leaf, at - out * long * 0.12, out, across, long, long * 0.95, BOUGHS[rng.randi() % 4], true, false, heart, rng.randf(), Vector2(lerpf(shade.x, 1.0, t * 0.6), 1.0), 0.22)

func _along(pts: Array, t: float) -> Vector3:
	var f := t * (pts.size() - 1)
	var i := mini(int(f), pts.size() - 2)
	return pts[i].lerp(pts[i + 1], f - i)

func _way(pts: Array, t: float) -> Vector3:
	var i := mini(int(t * (pts.size() - 1)), pts.size() - 2)
	return (pts[i + 1] - pts[i]).normalized()

func _grow_fir(rng: RandomNumberGenerator, bark: Part, leaf: Part) -> void:
	var tall: float = TALL[FIR]
	var g: float = GIRTH[FIR]
	var ys := [-0.6, 0.1, 0.6]
	for i in 7:
		ys.append(lerpf(1.5, tall, i / 6.0))
	var pts := []
	var radii := []
	var bend := rng.randf() * TAU
	for y: float in ys:
		var t := clampf(y / tall, 0.0, 1.0)
		pts.append(Vector3(sin(t * 2.6 + bend), 0.0, cos(t * 2.1 + bend)) * 0.12 * t + Vector3(0, y, 0))
		radii.append(maxf(g * (1.0 - t) * (1.6 if y < 0.0 else (1.25 if y < 0.2 else 1.0)), 0.025))
	_tube(bark, pts, radii, 7)
	# Whorls of branches up it, long and hanging low down, short and lifted at the top.
	var bare := tall * rng.randf_range(0.1, 0.2)
	var h := bare
	var turn := rng.randf() * TAU
	while h < tall - 0.5:
		var t := (h - bare) / (tall - bare)
		var reach := lerpf(3.9, 0.5, pow(t, 0.8))
		var n := 6 if t < 0.55 else (5 if t < 0.85 else 4)
		var at := _on(pts, h)
		turn += 0.6
		for k in n:
			var a := turn + TAU * k / n + rng.randf_range(-0.2, 0.2)
			var lift := lerpf(-0.32, 0.4, t) + rng.randf_range(-0.1, 0.1)
			var out := Vector3(cos(a) * cos(lift), sin(lift), sin(a) * cos(lift))
			var long := reach * rng.randf_range(0.8, 1.12)
			var from := at + Vector3(0, rng.randf_range(-0.15, 0.15), 0)
			if long > 1.6:
				_tube(bark, [from, from + out * long * 0.4, from + out * long * 0.75 + Vector3.UP * long * 0.04], [0.05 * long / 3.0 + 0.012, 0.03 * long / 3.0 + 0.01, 0.008], 3)
			var rect: Rect2 = TWIGS[2 + rng.randi() % 2] if long > 1.4 else TWIGS[rng.randi() % 2]
			var across := out.cross(Vector3.UP).normalized()
			var shade := Vector2(0.15, 1.0)
			var heart := Vector3(0, from.y - 1.0, 0)
			var wide := long * rect.size.x / rect.size.y * 1.15
			_card(leaf, from, out, across, long, wide, rect, true, false, heart, rng.randf(), shade, 0.3)
			_card(leaf, from + out * long * 0.1, (out + Vector3.DOWN * 0.22).normalized(), out.cross(across).normalized(), long * 0.85, wide * 0.6, TWIGS[rng.randi() % 2], true, false, heart, rng.randf(), shade)
		h += lerpf(0.75, 0.4, t)
	# And the leader.
	for k in 3:
		var a := PI * k / 3.0
		_card(leaf, Vector3(pts[pts.size() - 1].x, tall - 1.3, pts[pts.size() - 1].z), Vector3.UP, Vector3(cos(a), 0, sin(a)), 1.7, 1.2, TWIGS[k % 2], true, false, Vector3(0, tall - 3.0, 0), rng.randf(), Vector2(0.5, 1.0))

func _plain_broad(rng: RandomNumberGenerator, p: Part, n: int, bigger: float) -> void:
	# From far off: a post and a couple of dozen big sprays for a crown.
	var tall: float = TALL[BROAD]
	var g: float = GIRTH[BROAD]
	_tube(p, [Vector3(0, -0.6, 0), Vector3(0, tall * 0.34, 0), Vector3(0, tall * 0.72, 0)], [g * 1.2, g * 0.72, g * 0.22], 5)
	var heart := Vector3(0, tall * 0.66, 0)
	for i in n:
		var y := 1.0 - 2.0 * (i + 0.5) / n
		var a := i * 2.39996
		var out := Vector3(cos(a) * sqrt(1.0 - y * y), y * 0.8 + 0.15, sin(a) * sqrt(1.0 - y * y)).normalized()
		var long := tall * rng.randf_range(0.36, 0.44) * bigger
		var across := out.cross(Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1))).normalized()
		_card(p, heart + out * tall * 0.02 + Vector3(0, rng.randf_range(-0.6, 0.6), 0), out, across, long, long * 1.05, BOUGHS[i % 4], true, false, heart, rng.randf(), Vector2(0.3, 1.0))

func _plain_fir(rng: RandomNumberGenerator, p: Part, tiers: int, round: int, bigger: float) -> void:
	var tall: float = TALL[FIR]
	var g: float = GIRTH[FIR]
	_tube(p, [Vector3(0, -0.6, 0), Vector3(0, tall * 0.5, 0), Vector3(0, tall, 0)], [g * 1.4, g * 0.6, 0.03], 4)
	for i in tiers:
		var t := float(i) / (tiers - 1)
		var h := lerpf(tall * 0.16, tall - 1.6, t)
		var reach := lerpf(4.1, 0.9, pow(t, 0.8)) * bigger
		for k in round:
			var a := i * 0.9 + TAU * k / float(round)
			# Hanging, as a fir's boughs do: and so seen from the side, where level ones were lines.
			var lift := lerpf(-0.6, -0.05, t)
			var out := Vector3(cos(a) * cos(lift), sin(lift), sin(a) * cos(lift))
			_card(p, Vector3(0, h, 0), out, out.cross(Vector3.UP).normalized(), reach, reach * 1.45 * bigger, TWIGS[2 + (i + k) % 2], true, false, Vector3(0, h - 1.0, 0), rng.randf(), Vector2(0.2, 1.0), 0.3)
	for k in 2:
		_card(p, Vector3(0, tall - 1.5, 0), Vector3.UP, Vector3(cos(PI * k / 2.0), 0, sin(PI * k / 2.0)), 1.9, 1.4, TWIGS[k], true, false, Vector3(0, tall - 3.0, 0), rng.randf(), Vector2(0.5, 1.0))

func _flakes(rng: RandomNumberGenerator, p: Part, kind: int, many: int, bigger: float) -> void:
	# What a tree's shadow is thrown by: a post and a cloud of plain flakes where its leaves are, with the gaps
	# between them for the sun to come through. Never seen itself.
	var tall: float = TALL[kind]
	var g: float = GIRTH[kind]
	_tube(p, [Vector3(0, -0.6, 0), Vector3(0, tall * 0.4, 0), Vector3(0, tall * 0.8, 0)], [g * 1.4, g * 0.75, g * 0.15], 5)
	for i in many:
		var first := p.v.size()
		var at: Vector3
		var size: float
		if kind == BROAD:
			var out := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized() * pow(rng.randf(), 0.45)
			at = Vector3(0, tall * 0.68, 0) + out * Vector3(tall * 0.3, tall * 0.25, tall * 0.3)
			size = rng.randf_range(0.6, 1.2) * bigger
		else:
			var t := pow(rng.randf(), 1.3)
			var a := rng.randf() * TAU
			var reach := lerpf(3.9, 0.4, pow(t, 0.8)) * sqrt(rng.randf())
			at = Vector3(cos(a) * reach, lerpf(tall * 0.14, tall - 0.3, t), sin(a) * reach)
			size = rng.randf_range(0.45, 0.9) * bigger
		for k in 3:
			p.v.append(at + Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.5, 0.5), rng.randf_range(-1, 1)) * size)
			p.n.append(Vector3.UP)
			p.uv.append(Vector2.ZERO)
			p.col.append(Color(1, 1, 1, 1))
		p.idx.append_array([first, first + 1, first + 2])

# ---- the woods ----

func add(one: Dictionary) -> void:
	var c: Vector2i = one["column"]
	columns[c] = one
	dirty[_tile(c)] = true

func remove(c: Vector2i) -> void:
	if columns.erase(c):
		dirty[_tile(c)] = true

func _tile(c: Vector2i) -> Vector2i:
	return Vector2i(floori(float(c.x) / TILE), floori(float(c.y) / TILE))

func tick(delta: float) -> void:
	var done := 0
	for t: Vector2i in dirty.keys():
		_draw(t)
		dirty.erase(t)
		done += 1
		if done >= 3:
			break
	for f: Dictionary in falling.duplicate():
		_fall(f, delta)

func _shape_of(id: int, kind: int, size := 1.0) -> int:
	if kind == BROAD and size >= GRAND_FROM:
		return int(SHAPES[kind]) + (id >> 3) % GRAND_SHAPES
	return (id >> 3) % int(SHAPES[kind])

# A tree as it stands, for the mesh of its whole shape: the great shapes are grown big and drawn smaller.
func _whole_stand(xf: Transform3D, kind: int, size: float) -> Transform3D:
	return xf.scaled_local(Vector3.ONE / GRAND) if kind == BROAD and size >= GRAND_FROM else xf

func _stand(one: Dictionary, i: int) -> Transform3D:
	# Each tree turned its own way and a little taller or stouter than the next.
	var at: Vector4 = one["at"][i]
	var id: int = one["ids"][i]
	var size := at.w
	var stout := 0.9 + 0.2 * float((id >> 9) & 255) / 255.0
	var lank := 0.9 + 0.25 * float((id >> 17) & 255) / 255.0
	var b := Basis(Vector3.UP, float(one["more"][i].x) * TAU).scaled(Vector3(size * stout, size * lank, size * stout))
	return Transform3D(b, Vector3(at.x, at.y, at.z))

func crowns_near(c: Vector2i) -> PackedVector4Array:
	# The crowns standing over a column and those round it: what grows there asks (ferns keep to shade).
	var out := PackedVector4Array()
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			var one: Variant = columns.get(c + Vector2i(dx, dy))
			if one == null:
				continue
			var ids: PackedInt64Array = one["ids"]
			for i in ids.size():
				if felled.has(ids[i]):
					continue
				var at: Vector4 = one["at"][i]
				out.append(Vector4(at.x, at.z, (1.2 + at.w * 3.8) if int(one["more"][i].y) == BROAD else (0.9 + at.w * 2.6), 1.0))
	return out

func crowns() -> PackedVector4Array:
	# Every tree's crown as the canopy map wants it: where (x, z), how far it reaches, how thick. Where one was
	# felled a little of its shade is kept: grass is slow to come back over what lay under it.
	var out := PackedVector4Array()
	for c: Vector2i in columns:
		var one: Dictionary = columns[c]
		var ids: PackedInt64Array = one["ids"]
		for i in ids.size():
			var at: Vector4 = one["at"][i]
			var broad := int(one["more"][i].y) == BROAD
			var reach := (1.2 + at.w * 3.8) if broad else (0.9 + at.w * 2.6)
			out.append(Vector4(at.x, at.z, reach, (0.3 if felled.has(ids[i]) else 1.0) * (1.0 if broad else 0.8)))
	return out

func _draw(t: Vector2i) -> void:
	changed += 1
	for node: Node in tiles.get(t, []):
		node.queue_free()
	tiles.erase(t)
	var near := {}      # mesh -> [[transform, colour]]
	var far := {}
	var further := {}
	var cut := {}
	var dark := {}
	var dark_far := {}
	for dx in TILE:
		for dy in TILE:
			var one: Variant = columns.get(Vector2i(t.x * TILE + dx, t.y * TILE + dy))
			if one == null:
				continue
			var ids: PackedInt64Array = one["ids"]
			for i in ids.size():
				var id := ids[i]
				var kind := int(one["more"][i].y)
				var xf := _stand(one, i)
				# A wood is not one green: stands of a darker, bluer kind run through it, with odd ones of each among
				# the other.
				var stand := sin(xf.origin.x * 0.021 + 1.3) * sin(xf.origin.z * 0.017 - 0.6) + sin(xf.origin.x * 0.006 + xf.origin.z * 0.009) * 0.6
				var dark_kind := clampf(smoothstep(-0.15, 0.35, stand + (float((id >> 5) & 255) / 255.0 - 0.5) * 0.9), 0.0, 1.0)
				var own := Color(float(id & 255) / 255.0, float((id >> 24) & 255) / 255.0, dark_kind, 0.0)
				if felled.has(id):
					if felled[id] == 1:
						_put(cut, stumps[kind], xf, own)
					continue
				var size: float = one["at"][i].w
				_put(near, whole[kind][_shape_of(id, kind, size)], _whole_stand(xf, kind, size), own)
				_put(far, plain[kind], xf, own)
				_put(further, plainer[kind], xf, own)
				_put(dark, shades[kind], xf, own)
				_put(dark_far, shades_far[kind], xf, own)
	var nodes := []
	for mesh: Mesh in near:
		nodes.append(_batch(mesh, near[mesh], 0.0, NEAR, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF))
	for mesh: Mesh in far:
		nodes.append(_batch(mesh, far[mesh], NEAR, MID, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF))
	for mesh: Mesh in further:
		nodes.append(_batch(mesh, further[mesh], MID, 0.0, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF))
	for mesh: Mesh in dark:
		nodes.append(_batch(mesh, dark[mesh], 0.0, SHADE_NEAR, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY))
	for mesh: Mesh in dark_far:
		nodes.append(_batch(mesh, dark_far[mesh], SHADE_NEAR, SHADE_FAR, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY))
	for mesh: Mesh in cut:
		nodes.append(_batch(mesh, cut[mesh], 0.0, 150.0, GeometryInstance3D.SHADOW_CASTING_SETTING_ON))
	if not nodes.is_empty():
		tiles[t] = nodes

func _put(into: Dictionary, mesh: Mesh, xf: Transform3D, own: Color) -> void:
	if not into.has(mesh):
		into[mesh] = []
	into[mesh].append([xf, own])

func _batch(mesh: Mesh, those: Array, from: float, to: float, shadow: int) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = those.size()
	for i in those.size():
		mm.set_instance_transform(i, those[i][0])
		mm.set_instance_custom_data(i, those[i][1])
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.cast_shadow = shadow
	node.visibility_range_begin = from
	node.visibility_range_end = to
	node.visibility_range_begin_margin = MARGIN if from > 0.0 else 0.0
	node.visibility_range_end_margin = MARGIN if to > 0.0 else 0.0
	add_child(node)
	return node

func count() -> int:
	var n := 0
	for c in columns:
		n += columns[c]["ids"].size()
	return n

# ---- a tree as a thing in the world ----

func _each_near(p: Vector3, reach: int, each: Callable) -> void:
	var c := Vector2i(floori(p.x / chunk), floori(p.z / chunk))
	for dx in range(-reach, reach + 1):
		for dy in range(-reach, reach + 1):
			var one: Variant = columns.get(c + Vector2i(dx, dy))
			if one == null:
				continue
			for i in one["ids"].size():
				each.call(one, i)

func trunks_near(p: Vector3, out: PackedVector4Array) -> PackedVector4Array:
	# What stands in the way of someone walking: trunks, and stumps to their height.
	var got := []
	_each_near(p, 1, func(one: Dictionary, i: int) -> void:
		var at: Vector4 = one["at"][i]
		var r: float = GIRTH[int(one["more"][i].y)] * at.w
		if Vector2(p.x - at.x, p.z - at.z).length() < r + 2.0 and felled.get(one["ids"][i], 0) != 2:
			got.append(Vector4(at.x, at.y + (0.5 if felled.has(one["ids"][i]) else 2.9), at.z, r * 1.05)))
	for g: Vector4 in got:
		out.append(g)
	return out

func struck(from: Vector3, dir: Vector3, reach: float) -> Dictionary:
	# The standing tree a look along `dir` meets first, if any within reach.
	var best := {}
	_each_near(from, 1, func(one: Dictionary, i: int) -> void:
		if felled.has(one["ids"][i]):
			return
		var at: Vector4 = one["at"][i]
		var kind := int(one["more"][i].y)
		var r: float = GIRTH[kind] * at.w * 1.15 + 0.1
		var o := Vector2(from.x - at.x, from.z - at.z)
		var d := Vector2(dir.x, dir.z)
		var a := d.length_squared()
		if a < 1.0e-6:
			return
		var b := o.dot(d)
		var disc := b * b - a * (o.length_squared() - r * r)
		if disc < 0.0:
			return
		var t := (-b - sqrt(disc)) / a
		var y := from.y + dir.y * t
		if t < 0.0 or t > reach or y < at.y - 0.3 or y > at.y + float(TALL[kind]) * at.w * 0.55:
			return
		if best.is_empty() or t < best["t"]:
			best["t"] = t
			best["one"] = one
			best["i"] = i
			best["id"] = one["ids"][i]
			best["kind"] = kind
			best["size"] = at.w
			best["at"] = Vector3(at.x, at.y, at.z))
	return best

func blows(tree: Dictionary) -> int:
	# How many it takes to bring one down: a big one is a morning's work.
	return maxi(roundi(6.0 * tree["size"] * tree["size"] * (0.85 if tree["kind"] == FIR else 1.0)), 3)

func rooted(at: Vector3, r: float) -> Array:
	# The standing trees whose roots are in ground that has just gone.
	var out := []
	_each_near(at, 1, func(one: Dictionary, i: int) -> void:
		var p: Vector4 = one["at"][i]
		if not felled.has(one["ids"][i]) and Vector3(p.x, p.y, p.z).distance_to(at) < r + 0.4:
			out.append({"one": one, "i": i, "id": one["ids"][i], "kind": int(one["more"][i].y), "size": p.w, "at": Vector3(p.x, p.y, p.z)}))
	return out

func at_foot(at: Vector3) -> Dictionary:
	# The tree whose foot is here, as `struck` gives one.
	var best := {}
	_each_near(at, 1, func(one: Dictionary, i: int) -> void:
		var p: Vector4 = one["at"][i]
		if absf(p.x - at.x) < 0.05 and absf(p.z - at.z) < 0.05:
			best["one"] = one
			best["i"] = i
			best["id"] = one["ids"][i]
			best["kind"] = int(one["more"][i].y)
			best["size"] = p.w
			best["at"] = Vector3(p.x, p.y, p.z))
	return best

func down(id: int, how: int) -> void:
	# A tree somebody felled before we came: it is not drawn standing.
	if felled.get(id, 0) == how:
		return
	if how == 0:
		felled.erase(id) # it has grown again
		felled_at.erase(id)
	else:
		felled[id] = how
	for c: Vector2i in columns:
		if (columns[c]["ids"] as PackedInt64Array).has(id):
			dirty[_tile(c)] = true
			return

func fell(tree: Dictionary, away: Vector3, roots := false) -> float:
	# Down it comes, away from whoever cut it. What it gives in wood.
	var id: int = tree["id"]
	if felled.has(id):
		return 0.0
	felled[id] = 2 if roots else 1
	felled_at[id] = clock_now
	var one: Dictionary = tree["one"]
	var kind: int = tree["kind"]
	var t := _tile(one["column"])
	_draw(t)
	dirty.erase(t)
	var node := MeshInstance3D.new()
	var size: float = one["at"][tree["i"]].w
	node.mesh = whole[kind][_shape_of(id, kind, size)]
	var stand := _stand(one, tree["i"])
	node.transform = _whole_stand(stand, kind, size)
	add_child(node)
	var flat := Vector3(away.x, 0.0, away.z)
	flat = flat.normalized() if flat.length() > 0.01 else Vector3.FORWARD
	falling.append({"node": node, "stand": stand, "axis": Vector3.UP.cross(flat).normalized(), "angle": 0.0, "speed": 0.06, "down": false, "rest": 3.0, "size": tree["size"]})
	return float(WOOD[kind]) * tree["size"] * tree["size"]

func _fall(f: Dictionary, delta: float) -> void:
	var node: MeshInstance3D = f["node"]
	var stand: Transform3D = f["stand"]
	if not f["down"]:
		# Slow to start, then all at once.
		f["speed"] += delta * 0.8 * sin(f["angle"] + 0.12) # 3.2 s to the ground, as the recording of one has it
		f["angle"] = minf(f["angle"] + f["speed"] * delta, 1.5)
		if f["angle"] >= 1.5:
			f["down"] = true
			landed.emit(stand.origin, f["size"])
	else:
		f["rest"] -= delta
		if f["rest"] <= 0.0:
			node.queue_free()
			falling.erase(f)
			return
	# Lying there it is taken up: limbed and carried off, the last of it sinking from sight.
	var gone := 1.0 - clampf(f["rest"] / 1.2, 0.0, 1.0)
	node.transform = Transform3D(Basis(f["axis"], f["angle"]) * stand.basis.scaled(Vector3.ONE * (1.0 - gone * 0.6)), stand.origin + Vector3.DOWN * gone * 1.5)


const REGROW_SECS := 3600.0 # three days of the world's clock
var clock_now := 0.0

func regrow(clock: float, from: Vector3) -> void:
	# Playing alone: a tree down this long stands again, once whoever plays is far enough off not to see it come.
	clock_now = clock
	for id: int in felled.keys():
		if not felled_at.has(id):
			felled_at[id] = clock # down before we began: counted from now
		if clock - float(felled_at[id]) < REGROW_SECS:
			continue
		var seen := false
		for c: Vector2i in columns:
			var ids: PackedInt64Array = columns[c]["ids"]
			var i := ids.find(id)
			if i < 0:
				continue
			var at: Vector4 = columns[c]["at"][i]
			seen = Vector2(at.x - from.x, at.z - from.z).length() <= 70.0
			break
		if not seen:
			down(id, 0) # far off, or further than the trees we hold
