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
var marks: Array = []       # others to show on the compass: {bearing, colour, said: words under it, if any}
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
var making_open := false    # the list of what can be made is up
var making_title := "Making" # or what the trader offers, in the same rows
var making_close := "Tab closes"
var making: Array = []      # its rows: {name, needs, what, why, can, known}
var knows: Array = []       # what there is to know: {name, known, how}
var learned := ""           # what has just come to be known, said large for a while
var learned_for := 0.0
var words: Font
var hint := ""              # what a click does now, said over the buttons
var alone := true           # playing alone: a castle can be asked for
var building := false       # the mode: going about, or working the ground
var using := 0              # the tool in build mode: 0 pick, 1 lay, 2 flatten, 3 smooth
var reach := 1.5            # how wide the tool works
var buttons: Array = []     # what can be pressed, as drawn: [Rect2, what]

## What is pressed at a place, or "".
func button_at(at: Vector2) -> String:
	for b: Array in buttons:
		if (b[0] as Rect2).has_point(at):
			return b[1]
	return ""

func _button(at: Vector2, name: String, key: String, what: String, on: bool) -> float:
	var wide := words.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + (words.get_string_size(key, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x + 8.0 if key != "" else 0.0) + 22.0
	var r := Rect2(at, Vector2(wide, 28.0))
	# (Dark enough to be read over pale sand, which the rest of this is not asked to be.)
	draw_rect(r, Color(0.05, 0.06, 0.07, 0.92 if on else 0.72))
	if on:
		draw_rect(r, Color(0.85, 0.72, 0.36), false, 1.0)
	_text(at + Vector2(11.0, 19.0), name, 13, INK if on else Color(INK, 0.78))
	if key != "":
		_text(at + Vector2(0.0, 19.0), key, 11, Color(INK, 0.6), HORIZONTAL_ALIGNMENT_RIGHT, wide - 10.0)
	buttons.append([r, what])
	return wide + 6.0

func _modes(s: Vector2) -> void:
	# The mode, and in build mode the tools: over what is carried, in the middle.
	buttons.clear()
	var all := [["Normal", "", "normal", not building], ["Build", "B", "build", building]]
	if building:
		all.append_array([["Pick", "", "dig", using == 0], ["Lay", "E", "lay", using == 1], ["Flatten", "Q", "flatten", using == 2], ["Smooth", "Z", "smooth", using == 3]])
		all.append(["Castle", "F9", "castle", false])
	# (Laid out once to find how wide, then drawn.)
	var wide := 0.0
	for b: Array in all:
		wide += words.get_string_size(b[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + (words.get_string_size(b[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x + 8.0 if b[1] != "" else 0.0) + 28.0
	wide += 14.0 if building else 0.0
	if hint != "":
		var long := words.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 24.0
		draw_rect(Rect2(s.x * 0.5 - long * 0.5, s.y - 130.0, long, 26.0), Color(0.05, 0.06, 0.07, 0.72))
		_text(Vector2(0.0, s.y - 112.0), hint, 13, INK, HORIZONTAL_ALIGNMENT_CENTER, s.x)
	var at := Vector2(s.x * 0.5 - wide * 0.5, s.y - 98.0)
	for i in all.size():
		if i == 2:
			at.x += 14.0
		at.x += _button(at, all[i][0], all[i][1], all[i][2], all[i][3])
	if building:
		draw_rect(Rect2(at, Vector2(96.0, 28.0)), Color(0.05, 0.06, 0.07, 0.72))
		_text(at + Vector2(10.0, 19.0), "reach %.1f   [ ]" % reach, 11, Color(INK, 0.78))

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	words = ThemeDB.fallback_font

func _process(delta: float) -> void:
	learned_for = maxf(learned_for - delta, 0.0)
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
			_text(Vector2(x, s.y - 52.0), "worth %d" % worth, 12, DIM, HORIZONTAL_ALIGNMENT_RIGHT, each * bag.size() - 6.0)
	_modes(s)
	if making_open:
		_making(s)
	if learned_for > 0.0:
		var fade := clampf(learned_for, 0.0, 1.0)
		_text(Vector2(0.0, 118.0), "Learned", 12, Color(DIM, DIM.a * fade), HORIZONTAL_ALIGNMENT_CENTER, s.x)
		_text(Vector2(0.0, 144.0), learned, 22, Color(INK, fade), HORIZONTAL_ALIGNMENT_CENTER, s.x)
	if warning != "":
		_text(Vector2(0.0, 74.0), warning, 15, Color(1.0, 0.82, 0.45), HORIZONTAL_ALIGNMENT_CENTER, s.x)
	if dark > 0.0:
		draw_rect(Rect2(Vector2.ZERO, s), Color(0.0, 0.0, 0.0, clampf(dark, 0.0, 1.0)))

func _making(s: Vector2) -> void:
	# What can be made, down the left: a row for each thing, its number the key that makes it.
	var wide := 372.0
	var row := 44.0
	var tall := 34.0 + row * making.size() + (38.0 if not knows.is_empty() else 8.0)
	for k: Dictionary in knows:
		tall += 22.0 if k["known"] else 36.0
	var at := Vector2(18.0, maxf((s.y - tall) * 0.5, 96.0))
	draw_rect(Rect2(at, Vector2(wide, tall)), Color(BACK, 0.82))
	_text(at + Vector2(12.0, 21.0), making_title, 14, INK)
	_text(at + Vector2(12.0, 21.0), making_close, 11, DIM, HORIZONTAL_ALIGNMENT_RIGHT, wide - 24.0)
	var y := at.y + 34.0
	for i in making.size():
		var m: Dictionary = making[i]
		var ink := INK if m["can"] else DIM
		draw_rect(Rect2(at.x + 12.0, y + 2.0, 20.0, 20.0), Color(INK, 0.9 if m["can"] else 0.12))
		draw_string(words, Vector2(at.x + 12.0, y + 17.0), str(i + 1), HORIZONTAL_ALIGNMENT_CENTER, 20.0, 13, Color(0.05, 0.06, 0.07) if m["can"] else DIM)
		_text(Vector2(at.x + 42.0, y + 15.0), m["name"], 14, ink)
		_text(Vector2(at.x + 42.0, y + 15.0), m["needs"], 12, DIM, HORIZONTAL_ALIGNMENT_RIGHT, wide - 54.0)
		_text(Vector2(at.x + 42.0, y + 32.0), m["why"] if m["why"] != "" else m["what"], 11, Color(1.0, 0.82, 0.45, 0.8) if m["why"] != "" and m["known"] else DIM)
		y += row
	if knows.is_empty():
		return
	y += 10.0
	_text(Vector2(at.x + 12.0, y + 8.0), "Known", 12, DIM)
	y += 18.0
	for k: Dictionary in knows:
		_text(Vector2(at.x + 12.0, y + 10.0), k["name"], 12, INK if k["known"] else DIM)
		if not k["known"]:
			_text(Vector2(at.x + 12.0, y + 25.0), "to learn it: " + k["how"], 11, DIM)
		y += 22.0 if k["known"] else 36.0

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
		if m.has("said"):
			_text(Vector2(x - 40.0, y + 58.0), m["said"], 11, m["colour"], HORIZONTAL_ALIGNMENT_CENTER, 80.0)
	draw_line(Vector2(s.x * 0.5, y), Vector2(s.x * 0.5, y + 6.0), INK, 2.0)
	_text(Vector2(s.x * 0.5 - 30.0, y + 44.0), "%03d" % posmod(roundi(bearing), 360), 11, DIM, HORIZONTAL_ALIGNMENT_CENTER, 60.0)
