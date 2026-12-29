class_name TerrainHud
extends Control
## What the player is told while playing: which way they face, how they are (health, breath, wind for running),
## the hour and the weather, how deep they are, and what they carry. `terrain_demo.gd` fills in the numbers each
## frame; this only draws them. Plain on purpose: thin bars and small words over the picture.

const INK := Color(0.93, 0.93, 0.90)
const DIM := Color(0.93, 0.93, 0.90, 0.55)
const BACK := Color(0.05, 0.06, 0.07, 0.55)
const HEALTH := Color(0.78, 0.25, 0.22)
const WIND := Color(0.85, 0.72, 0.36)
const BREATH := Color(0.42, 0.66, 0.86)
const HARM := Color(0.55, 0.05, 0.03)
const POINTS := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
const TAPE := 150.0         # degrees of the horizon the compass shows

var bearing := 0.0          # degrees round from north, clockwise
var marks: Array = []       # others to show on the compass: {bearing, colour}
var health := 100.0
var wind := 100.0
var breath := 100.0
var hurt := 0.0             # just hurt: the edges of the picture redden, fading
var dark := 0.0             # the picture gone dark: fallen
var hour := ""
var sky := ""
var where := ""
var warning := ""
var bag: Array = []         # what is carried: {name, count, colour, held}
var worth := 0              # and what it would all fetch, in coin
var words: Font

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	words = ThemeDB.fallback_font

func _process(_delta: float) -> void:
	queue_redraw()

func _text(at: Vector2, what: String, size: int, colour: Color, align := HORIZONTAL_ALIGNMENT_LEFT, wide := -1.0) -> void:
	draw_string_outline(words, at, what, align, wide, size, 3, Color(0.0, 0.0, 0.0, 0.6))
	draw_string(words, at, what, align, wide, size, colour)

func _bar(at: Vector2, wide: float, share: float, colour: Color, name: String) -> void:
	draw_rect(Rect2(at, Vector2(wide, 7.0)), BACK)
	draw_rect(Rect2(at, Vector2(wide * clampf(share, 0.0, 1.0), 7.0)), colour)
	_text(at + Vector2(wide + 8.0, 8.0), name, 12, DIM)

func _draw() -> void:
	var s := size
	if hurt > 0.01:
		# Red in from the edges, not over the middle where the looking is done.
		var deep := 90.0 * hurt
		var c := Color(HARM, 0.5 * hurt)
		draw_rect(Rect2(0.0, 0.0, s.x, deep), c)
		draw_rect(Rect2(0.0, s.y - deep, s.x, deep), c)
		draw_rect(Rect2(0.0, deep, deep, s.y - deep * 2.0), c)
		draw_rect(Rect2(s.x - deep, deep, deep, s.y - deep * 2.0), c)
	_compass(s)
	# How they are: bottom left.
	var at := Vector2(18.0, s.y - 58.0)
	_bar(at, 180.0, health / 100.0, HEALTH, "%d" % ceili(health))
	_bar(at + Vector2(0.0, 13.0), 180.0, wind / 100.0, WIND, "")
	if breath < 99.5:
		_bar(at + Vector2(0.0, 26.0), 180.0, breath / 100.0, BREATH, "air")
	# Where and when: bottom right.
	_text(Vector2(s.x - 318.0, s.y - 44.0), hour, 15, INK, HORIZONTAL_ALIGNMENT_RIGHT, 300.0)
	_text(Vector2(s.x - 318.0, s.y - 26.0), sky, 12, DIM, HORIZONTAL_ALIGNMENT_RIGHT, 300.0)
	_text(Vector2(s.x - 318.0, s.y - 10.0), where, 12, DIM, HORIZONTAL_ALIGNMENT_RIGHT, 300.0)
	# What is carried: along the bottom.
	if not bag.is_empty():
		var each := 74.0
		var x := s.x * 0.5 - each * bag.size() * 0.5
		for i in bag.size():
			var b: Dictionary = bag[i]
			var r := Rect2(x + i * each, s.y - 46.0, each - 6.0, 34.0)
			draw_rect(r, BACK)
			if b.get("held", false):
				draw_rect(r, INK, false, 1.0)
			draw_rect(Rect2(r.position + Vector2(6.0, 6.0), Vector2(10.0, 22.0)), b["colour"])
			_text(r.position + Vector2(22.0, 14.0), b["name"], 11, DIM)
			_text(r.position + Vector2(22.0, 29.0), str(b["count"]), 14, INK)
		if worth > 0:
			_text(Vector2(x, s.y - 52.0), "worth %d" % worth, 12, DIM)
	if warning != "":
		_text(Vector2(0.0, 74.0), warning, 15, Color(1.0, 0.82, 0.45), HORIZONTAL_ALIGNMENT_CENTER, s.x)
	if dark > 0.0:
		draw_rect(Rect2(Vector2.ZERO, s), Color(0.0, 0.0, 0.0, clampf(dark, 0.0, 1.0)))

func _compass(s: Vector2) -> void:
	# A strip of the horizon, the way faced in the middle.
	var wide := minf(460.0, s.x * 0.5)
	var left := s.x * 0.5 - wide * 0.5
	var y := 18.0
	draw_rect(Rect2(left, y, wide, 26.0), BACK)
	var per := wide / TAPE
	var first := int(floor((bearing - TAPE * 0.5) / 5.0)) * 5
	for d in range(first, first + int(TAPE) + 10, 5):
		var x := left + wide * 0.5 + (d - bearing) * per
		if x < left + 2.0 or x > left + wide - 2.0:
			continue
		var round := posmod(d, 360)
		if round % 45 == 0:
			var main := round % 90 == 0
			draw_line(Vector2(x, y + 19.0), Vector2(x, y + 26.0), INK, 1.0)
			_text(Vector2(x - 20.0, y + 15.0), POINTS[round / 45], 14 if main else 11, INK if main else DIM, HORIZONTAL_ALIGNMENT_CENTER, 40.0)
		elif round % 15 == 0:
			draw_line(Vector2(x, y + 21.0), Vector2(x, y + 26.0), DIM, 1.0)
	for m: Dictionary in marks:
		var off := wrapf(float(m["bearing"]) - bearing, -180.0, 180.0)
		var x := left + wide * 0.5 + clampf(off, -TAPE * 0.5, TAPE * 0.5) * per
		draw_rect(Rect2(x - 2.0, y + 27.0, 4.0, 4.0), m["colour"])
	draw_line(Vector2(s.x * 0.5, y), Vector2(s.x * 0.5, y + 6.0), INK, 2.0)
	_text(Vector2(s.x * 0.5 - 30.0, y + 44.0), "%03d" % posmod(roundi(bearing), 360), 11, DIM, HORIZONTAL_ALIGNMENT_CENTER, 60.0)
