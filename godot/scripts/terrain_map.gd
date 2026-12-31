class_name TerrainMap
extends Control
## The map: the country as a sheet (`terrain_map.gdshader`) with what is on it drawn over, either the whole
## screen (M), to be dragged about, zoomed and marked, or `small`, the corner of the screen with the player in
## its middle. `terrain_demo.gd` gives it the pictures `TerrainWorld.chart_take` draws and says each frame where
## everybody is. The map is of the country as it was made: what has been dug or built is not on it.

const INK := Color(0.93, 0.93, 0.90)
const DIM := Color(0.93, 0.93, 0.90, 0.6)
const BACK := Color(0.05, 0.06, 0.07, 0.78)
const PRINT := Color(0.13, 0.11, 0.09)          # what is written on the sheet itself
const PAPER := Color(0.96, 0.95, 0.90, 0.75)
const WATER_PRINT := Color(0.12, 0.26, 0.42)
const YOU := Color(0.86, 0.27, 0.14)
const OTHER := Color(0.16, 0.42, 0.86)
const TRADER := Color(0.93, 0.70, 0.20)
const MARK := Color(0.72, 0.16, 0.48)
const WHOLE := 0                                 # the pictures asked for, by id
const FIRST := ["Har", "Brim", "Stane", "Cald", "Wether", "Rook", "Grey", "Thorn", "Kel", "Mar", "Eld", "Scar", "Dun", "Holm", "Ash", "Lang", "Hes", "Arn", "Blea", "Raven", "Whin", "Mickle", "Gars", "Ulf"]
const TOP_LAST := ["fell", "pike", "crag", "law", "rigg", "dod", "barrow", "edge", "stone", "how", "seat", "knott"]
const LAKE_LAST := ["dale", "thwaite", "mer", "wick", "by", "ness", "holm", "beck", "side", "garth"]

signal marked(at: Vector2)

var small := false
var id := 2                      # which nearer picture is this one's
var world := 16384.0
var seed_of := 7
var centre := Vector2(8192.0, 8192.0)
var mpp := 8.0                   # units of ground to a dot of the screen
var me := Vector2.ZERO
var facing := 0.0
var people: Array = []           # {at, name}
var trader := Vector2.INF
var mark := Vector2.INF
var tops := PackedVector3Array() # (x, height, z)
var lakes := PackedVector3Array()# (x, area, z)
var terrain: TerrainWorld
var sheet: ColorRect
var over: Control
var mat: ShaderMaterial
var words: Font
var near := Rect2()              # what the nearer picture is of
var asked := false               # one is being drawn
var drag := false
var dragged := 0.0
var pointer := Vector2.ZERO
var written: Array = []          # where there are words on the sheet this frame

func _init(corner := false) -> void:
	small = corner
	id = 1 if corner else 2
	mpp = 2.5 if corner else 8.0

func _ready() -> void:
	words = ThemeDB.fallback_font
	mouse_filter = Control.MOUSE_FILTER_IGNORE if small else Control.MOUSE_FILTER_STOP
	clip_contents = true
	mat = ShaderMaterial.new()
	mat.shader = load("res://scripts/terrain_map.gdshader")
	mat.set_shader_parameter("edge", 1.0 if small else 0.0)
	mat.set_shader_parameter("world", world)
	sheet = ColorRect.new()
	sheet.material = mat
	sheet.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheet.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(sheet)
	over = Control.new()
	over.mouse_filter = Control.MOUSE_FILTER_IGNORE
	over.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	over.draw.connect(_over)
	add_child(over)

## The two pictures of a drawn map (`TerrainWorld.chart_take`): its heights and its look.
static func pictures(d: Dictionary) -> Array:
	var n: int = d["n"]
	var high := Image.create_from_data(n, n, false, Image.FORMAT_RGF, (d["high"] as PackedFloat32Array).to_byte_array())
	high.convert(Image.FORMAT_RGH)
	var look := Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, d["look"])
	return [ImageTexture.create_from_image(high), ImageTexture.create_from_image(look)]

func whole(pics: Array, step: float) -> void:
	mat.set_shader_parameter("high", pics[0])
	mat.set_shader_parameter("look", pics[1])
	mat.set_shader_parameter("far_step", step)
	mat.set_shader_parameter("ready", 1.0)

func nearer(d: Dictionary) -> void:
	var pics := pictures(d)
	near = Rect2(d["x0"], d["z0"], d["span"], d["span"])
	mat.set_shader_parameter("high_near", pics[0])
	mat.set_shader_parameter("look_near", pics[1])
	mat.set_shader_parameter("near_rect", Vector4(near.position.x, near.position.y, near.size.x, 1.0))
	mat.set_shader_parameter("near_step", near.size.x / float(d["n"]))
	asked = false

func open_at(at: Vector2) -> void:
	centre = at
	mpp = clampf(mpp, _closest(), _furthest())

func _furthest() -> float:
	return world * 1.12 / maxf(minf(size.x, size.y), 64.0)

func _closest() -> float:
	return 0.5

## Each frame it is seen: keeps the sheet where it is looked at, and asks for a nearer picture when the one it
## has no longer covers what is in view (or is of far more than is).
func tend(world_of: TerrainWorld) -> void:
	terrain = world_of
	if small:
		centre = me
	centre = centre.clamp(Vector2.ZERO, Vector2(world, world))
	mat.set_shader_parameter("centre", centre)
	mat.set_shader_parameter("mpp", mpp)
	mat.set_shader_parameter("extent", size)
	over.queue_redraw()
	var view := Rect2(centre - size * mpp * 0.5, size * mpp)
	var want := maxf(view.size.x, view.size.y) * (2.5 if small else 1.5)
	var dots := 256 if small else 768
	if asked or want / dots > 6.0:
		return # the whole country's picture is as fine as a nearer one would be
	var inner := near.grow(-near.size.x * 0.06)
	if not inner.encloses(view) or near.size.x > want * 2.2:
		asked = true
		terrain.chart_ask(id, centre.x - want * 0.5, centre.y - want * 0.5, want, dots)

func _to_sheet(at: Vector2) -> Vector2:
	return (at - centre) / mpp + size * 0.5

func _to_world(at: Vector2) -> Vector2:
	return centre + (at - size * 0.5) * mpp

func _zoom(by: float, about: Vector2) -> void:
	var held := _to_world(about)
	mpp = clampf(mpp / by, _closest(), _furthest())
	centre = held - (about - size * 0.5) * mpp

func _gui_input(event: InputEvent) -> void:
	if small:
		return
	if event is InputEventMouseButton:
		pointer = event.position
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			_zoom(1.15, event.position)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			_zoom(1.0 / 1.15, event.position)
		elif event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				drag = true
				dragged = 0.0
			else:
				drag = false
				if dragged < 5.0:
					click(event.position)
		accept_event()
	elif event is InputEventMouseMotion:
		pointer = event.position
		if drag:
			centre -= event.relative * mpp
			dragged += event.relative.length()
		accept_event()
	elif event is InputEventMagnifyGesture:
		_zoom(event.factor, event.position)
		accept_event()
	elif event is InputEventPanGesture:
		centre += event.delta * mpp * 7.0
		accept_event()

## A click on the sheet: a mark is put there, or the mark is taken up if it was clicked on.
func click(at: Vector2) -> void:
	if mark != Vector2.INF and _to_sheet(mark).distance_to(at) < 14.0:
		mark = Vector2.INF
	else:
		mark = _to_world(at).clamp(Vector2.ZERO, Vector2(world, world))
	marked.emit(mark)

## The name of a top or a lake: made from where it is, so it is the same for everybody.
func name_of(at: Vector2, last: Array) -> String:
	var k := absi(hash(Vector3i(seed_of, roundi(at.x / 32.0), roundi(at.y / 32.0))))
	return "%s%s" % [FIRST[k % FIRST.size()], last[(k / 97) % last.size()]]

static func far_said(far: float) -> String:
	return "%d m" % (roundi(far / 10.0) * 10) if far < 1000.0 else "%.1f km" % (far / 1000.0)

## Whether there is room for words on the sheet, clear of what is written already; if so it is taken.
func _room(at: Vector2, what: String, size_of: int) -> bool:
	var wide := words.get_string_size(what, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size_of).x
	var r := Rect2(at.x - wide * 0.5 - 6.0, at.y - size_of - 14.0, wide + 12.0, size_of + 36.0)
	for w: Rect2 in written:
		if w.intersects(r):
			return false
	written.append(r)
	return true

func _print(at: Vector2, what: String, size_of: int, colour := PRINT, align := HORIZONTAL_ALIGNMENT_CENTER) -> void:
	var from := at - Vector2(100.0, 0.0) if align == HORIZONTAL_ALIGNMENT_CENTER else at
	var wide := 200.0 if align == HORIZONTAL_ALIGNMENT_CENTER else -1.0
	over.draw_string_outline(words, from, what, align, wide, size_of, 4, PAPER)
	over.draw_string(words, from, what, align, wide, size_of, colour)

func _text(at: Vector2, what: String, size_of: int, colour: Color, align := HORIZONTAL_ALIGNMENT_LEFT, wide := -1.0) -> void:
	over.draw_string(words, at, what, align, wide, size_of, colour)

func _dot(at: Vector2, colour: Color, r := 4.5) -> void:
	over.draw_circle(at, r + 1.5, Color(1.0, 1.0, 1.0, 0.95))
	over.draw_circle(at, r, colour)

func _kept(at: Vector2) -> Vector2:
	# In the corner map, what lies past the edge is shown at the edge, toward where it is.
	return at.clamp(Vector2(7.0, 7.0), size - Vector2(7.0, 7.0)) if small else at

func _over() -> void:
	var s := size
	written.clear()
	if not small:
		# Who and what is here is written first, and the country's names only where that leaves room.
		written.append(Rect2(_to_sheet(me) - Vector2(30.0, 30.0), Vector2(60.0, 60.0)))
		if trader != Vector2.INF:
			written.append(Rect2(_to_sheet(trader) - Vector2(34.0, 30.0), Vector2(68.0, 44.0)))
		if mark != Vector2.INF:
			written.append(Rect2(_to_sheet(mark) - Vector2(34.0, 24.0), Vector2(68.0, 50.0)))
		_names(s)
	if trader != Vector2.INF:
		var t := _kept(_to_sheet(trader))
		over.draw_set_transform(t, PI * 0.25)
		over.draw_rect(Rect2(-6.0, -6.0, 12.0, 12.0), Color(1.0, 1.0, 1.0, 0.95))
		over.draw_rect(Rect2(-4.5, -4.5, 9.0, 9.0), TRADER)
		over.draw_set_transform(Vector2.ZERO)
		if not small:
			_print(t + Vector2(0.0, -12.0), "Trader", 13)
	for p: Dictionary in people:
		var at := _kept(_to_sheet(p["at"]))
		_dot(at, OTHER)
		if not small and p.get("name", "") != "":
			_print(at + Vector2(0.0, -10.0), p["name"], 13)
	if mark != Vector2.INF:
		var at := _kept(_to_sheet(mark))
		over.draw_line(at, at + Vector2(0.0, -17.0), Color(1.0, 1.0, 1.0, 0.95), 4.0)
		over.draw_line(at, at + Vector2(0.0, -17.0), MARK, 2.0)
		over.draw_colored_polygon(PackedVector2Array([at + Vector2(1.0, -17.0), at + Vector2(12.0, -13.0), at + Vector2(1.0, -9.0)]), MARK)
		_dot(at, MARK, 2.5)
		if not small:
			_print(at + Vector2(0.0, 18.0), far_said(mark.distance_to(me)), 13)
	# The player: an arrow the way they face, over the wedge of ground they are looking at.
	var at := _to_sheet(me)
	var ahead := Vector2(-sin(facing), -cos(facing))
	var side := Vector2(-ahead.y, ahead.x)
	var reach := 46.0 if small else 70.0
	over.draw_colored_polygon(PackedVector2Array([at, at + (ahead + side * 0.55).normalized() * reach, at + ahead * reach * 1.04, at + (ahead - side * 0.55).normalized() * reach]), Color(YOU, 0.16))
	var arrow := PackedVector2Array([at + ahead * 11.0, at - ahead * 7.0 + side * 7.0, at - ahead * 3.0, at - ahead * 7.0 - side * 7.0])
	var rim := PackedVector2Array()
	for p in arrow:
		rim.append(at + (p - at) * 1.32)
	over.draw_colored_polygon(rim, Color(1.0, 1.0, 1.0, 0.95))
	over.draw_colored_polygon(arrow, YOU)
	if small:
		_text(Vector2(s.x * 0.5 - 20.0, 13.0), "N", 11, Color(PRINT, 0.8), HORIZONTAL_ALIGNMENT_CENTER, 40.0)
		return
	_furniture(s)

func _names(s: Vector2) -> void:
	# Kilometre squares, numbered along the top and down the left.
	var square := 1000.0 / mpp
	if square > 46.0:
		for k in range(int(ceil((centre.x - s.x * mpp * 0.5) / 1000.0)), int((centre.x + s.x * mpp * 0.5) / 1000.0) + 1):
			if k >= 0 and k <= int(world / 1000.0):
				_text(Vector2(_to_sheet(Vector2(k * 1000.0, 0.0)).x + 4.0, 15.0), str(k), 11, Color(PRINT, 0.55))
		for k in range(int(ceil((centre.y - s.y * mpp * 0.5) / 1000.0)), int((centre.y + s.y * mpp * 0.5) / 1000.0) + 1):
			if k >= 0 and k <= int(world / 1000.0):
				_text(Vector2(5.0, _to_sheet(Vector2(0.0, k * 1000.0)).y - 4.0), str(k), 11, Color(PRINT, 0.55))
	# The lakes and the tops: the biggest and the highest from far off, more of them closer to.
	var shown := clampi(int(90.0 / mpp), 5, 40)
	for i in mini(lakes.size(), shown):
		var l := lakes[i]
		if l.y < 9000.0:
			break
		var at := _to_sheet(Vector2(l.x, l.z))
		var called := name_of(Vector2(l.x, l.z), LAKE_LAST)
		if Rect2(Vector2.ZERO, s).grow(60.0).has_point(at) and _room(at, called + " Water", 14):
			var k := absi(hash(Vector2i(roundi(l.x), roundi(l.z))))
			var kind: String = "Tarn" if l.y < 70000.0 else ["Water", "Mere", "Water", "Lake"][k % 4]
			_print(at + Vector2(0.0, 5.0), "%s %s" % [called, kind], 14 if l.y > 400000.0 else 12, WATER_PRINT)
	for i in mini(tops.size(), shown):
		var t := tops[i]
		var at := _to_sheet(Vector2(t.x, t.z))
		if not Rect2(Vector2.ZERO, s).grow(60.0).has_point(at) or not _room(at, name_of(Vector2(t.x, t.z), TOP_LAST), 14):
			continue
		over.draw_colored_polygon(PackedVector2Array([at + Vector2(0.0, -6.0), at + Vector2(5.5, 4.0), at + Vector2(-5.5, 4.0)]), Color(PRINT, 0.85))
		_print(at + Vector2(0.0, -11.0), name_of(Vector2(t.x, t.z), TOP_LAST), 14 if i < 4 else 12)
		_print(at + Vector2(0.0, 18.0), str(roundi(t.y - 48.0)), 11, Color(PRINT, 0.8))

func _furniture(s: Vector2) -> void:
	# North, top right.
	var n := Vector2(s.x - 38.0, 58.0)
	over.draw_colored_polygon(PackedVector2Array([n + Vector2(0.0, -22.0), n + Vector2(7.0, 4.0), n + Vector2(0.0, -1.0), n + Vector2(-7.0, 4.0)]), PRINT)
	_print(n + Vector2(0.0, 20.0), "N", 13)
	# A scale: a round length about a tenth of the sheet across.
	var length := 120.0 * mpp
	var unit := pow(10.0, floorf(log(length) / log(10.0)))
	length = unit * (5.0 if length >= unit * 5.0 else (2.0 if length >= unit * 2.0 else 1.0))
	var from := Vector2(22.0, s.y - 56.0)
	var wide := length / mpp
	over.draw_rect(Rect2(from + Vector2(-1.0, -1.0), Vector2(wide + 2.0, 7.0)), PAPER)
	over.draw_rect(Rect2(from, Vector2(wide * 0.5, 5.0)), PRINT)
	over.draw_rect(Rect2(from, Vector2(wide, 5.0)), PRINT, false, 1.0)
	_print(from + Vector2(wide + 8.0, 7.0), ("%d km" % int(length / 1000.0)) if length >= 1000.0 else ("%d m" % int(length)), 12, PRINT, HORIZONTAL_ALIGNMENT_LEFT)
	# Along the bottom: what is under the pointer, and how the map is worked.
	over.draw_rect(Rect2(0.0, s.y - 32.0, s.x, 32.0), BACK)
	var under := _to_world(pointer)
	if terrain != null and Rect2(Vector2.ZERO, Vector2(world, world)).has_point(under):
		var h: float = terrain.land_height(under.x, under.y)
		var wet: float = terrain.water_level(under.x, under.y)
		var what := "water" if wet > h else "%d up" % roundi(h - 48.0)
		_text(Vector2(18.0, s.y - 11.0), "%d east, %d south   %s   %s from you" % [roundi(under.x), roundi(under.y), what, far_said(under.distance_to(me))], 13, INK)
	_text(Vector2(s.x - 618.0, s.y - 11.0), "Drag to move, scroll or pinch to zoom, click to set or lift a mark, M closes", 13, DIM, HORIZONTAL_ALIGNMENT_RIGHT, 600.0)
