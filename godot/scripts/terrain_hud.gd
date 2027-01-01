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
var todo := {}              # what to do next: {name, how, at, of, share (or none)}; empty when all is done
var talk: Array = []        # what has been said: {who, words, age, mine}, the newest last
var typing := false         # the line to say something on is open: all that was said is shown
var under := ""             # what a miner feels under their feet: "coal 9 m, bronze 17 m"
var here_from := 18.0       # how far down it starts: under the small map, where there is one
var here: Array = []        # who is in the world, in a joined one: the player first
var skills: Array = []      # what one is good at: {name, level, share, gives}
var learned_head := "Learned"
var gained := {}            # the skill just worked at: {name, level, share}, shown for a while
var gained_for := 0.0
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

const GOLD := Color(0.85, 0.72, 0.36)
const PANEL := Color(0.05, 0.06, 0.07, 0.78)
const WINDOW := Color(0.05, 0.06, 0.07, 0.93) # a list to be read: nearly solid, whatever is behind it
const SLOT := 58.0
var slot := 0
var slots: Array = []       # the hotbar in build mode: [name, how many (-1: a tool), texture's name, the tool]
var pictures := {}          # texture's name -> Texture2D, for the slots
var aimed_at := ""          # what a click would strike
var work := 0.0             # how far through a hard piece of digging, 0 to 1
var work_for := 0.0

func _button(at: Vector2, name: String, key: String, what: String, on: bool) -> float:
	var wide := words.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + (words.get_string_size(key, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x + 8.0 if key != "" else 0.0) + 22.0
	var r := Rect2(at, Vector2(wide, 28.0))
	draw_rect(r, Color(0.05, 0.06, 0.07, 0.92 if on else 0.72))
	if on:
		draw_rect(r, GOLD, false, 1.0)
	_text(at + Vector2(11.0, 19.0), name, 13, INK if on else Color(INK, 0.78))
	if key != "":
		_text(at + Vector2(0.0, 19.0), key, 11, Color(INK, 0.6), HORIZONTAL_ALIGNMENT_RIGHT, wide - 10.0)
	buttons.append([r, what])
	return wide + 6.0

func _tool_picture(r: Rect2, tool: int, ink: Color) -> void:
	# The tools are drawn, a few strokes each: a pick, a level with the ground pressed to it, a rise eased.
	var c := r.get_center()
	match tool:
		0:
			draw_line(c + Vector2(-11.0, 13.0), c + Vector2(8.0, -8.0), ink, 3.0, true)
			draw_arc(c + Vector2(2.0, 0.0), 13.0, -PI * 0.92, -PI * 0.12, 12, ink, 3.0, true)
		2:
			draw_line(c + Vector2(-15.0, 8.0), c + Vector2(15.0, 8.0), ink, 3.0, true)
			for x: float in [-8.0, 8.0]:
				draw_line(c + Vector2(x, -12.0), c + Vector2(x, 2.0), ink, 2.0, true)
				draw_colored_polygon(PackedVector2Array([c + Vector2(x - 5.0, -2.0), c + Vector2(x + 5.0, -2.0), c + Vector2(x, 5.0)]), ink)
		_:
			var line := PackedVector2Array()
			for i in 17:
				var t := i / 16.0
				line.append(c + Vector2(lerpf(-15.0, 15.0, t), sin(t * TAU) * 7.0 * (1.0 - t * 0.6)))
			draw_polyline(line, ink, 3.0, true)

## A made thing, by its name: a pick, an axe, a saw, or the frame bricks are pressed in.
func _thing_picture(r: Rect2, name: String, ink: Color) -> void:
	var c := r.get_center()
	var k := r.size.x / 58.0
	if name.contains("axe"):
		draw_line(c + Vector2(-9.0, 14.0) * k, c + Vector2(7.0, -12.0) * k, ink, 3.0, true)
		draw_colored_polygon(PackedVector2Array([c + Vector2(3.0, -14.0) * k, c + Vector2(16.0, -9.0) * k, c + Vector2(14.0, 3.0) * k, c + Vector2(1.0, -4.0) * k]), ink)
	elif name.contains("saw"):
		draw_line(c + Vector2(-15.0, -6.0) * k, c + Vector2(13.0, -6.0) * k, ink, 2.0, true)
		var teeth := PackedVector2Array()
		for i in 8:
			teeth.append(c + Vector2(-15.0 + i * 4.0, 2.0) * k)
			teeth.append(c + Vector2(-13.0 + i * 4.0, 7.0) * k)
		teeth.append(c + Vector2(13.0, 2.0) * k)
		draw_polyline(teeth, ink, 2.0, true)
		draw_line(c + Vector2(-15.0, -6.0) * k, c + Vector2(-15.0, 2.0) * k, ink, 2.0, true)
		draw_rect(Rect2(c + Vector2(13.0, -9.0) * k, Vector2(5.0, 14.0) * k), ink)
	elif name.contains("mould"):
		draw_rect(Rect2(c + Vector2(-14.0, -9.0) * k, Vector2(28.0, 18.0) * k), ink, false, 3.0)
		draw_line(c + Vector2(0.0, -9.0) * k, c + Vector2(0.0, 9.0) * k, ink, 3.0)
	else:
		draw_line(c + Vector2(-11.0, 13.0) * k, c + Vector2(8.0, -8.0) * k, ink, 3.0, true)
		draw_arc(c + Vector2(2.0, 0.0) * k, 13.0 * k, -PI * 0.92, -PI * 0.12, 12, ink, 3.0, true)

## What to do next, top left: the first thing not yet done of those there are, how it is done, and how far.
func _next(s: Vector2) -> void:
	if todo.is_empty() or making_open:
		return
	var at := Vector2(18.0, 18.0)
	var wide := 300.0
	var how: String = todo.get("how", "")
	var tall := 50.0 + (words.get_multiline_string_size(how, HORIZONTAL_ALIGNMENT_LEFT, wide - 20.0, 11).y if how != "" else 0.0) + (10.0 if todo.has("share") else 0.0)
	draw_rect(Rect2(at, Vector2(wide, tall)), PANEL)
	draw_rect(Rect2(at, Vector2(3.0, tall)), GOLD)
	_text(at + Vector2(12.0, 18.0), "Next", 11, DIM)
	_text(at + Vector2(12.0, 18.0), "%d of %d" % [todo["at"], todo["of"]], 11, DIM, HORIZONTAL_ALIGNMENT_RIGHT, wide - 22.0)
	_text(at + Vector2(12.0, 38.0), todo["name"], 15, INK)
	if how != "":
		draw_multiline_string(words, at + Vector2(12.0, 55.0), how, HORIZONTAL_ALIGNMENT_LEFT, wide - 20.0, 11, -1, DIM)
	if todo.has("share"):
		draw_rect(Rect2(at.x + 12.0, at.y + tall - 10.0, wide - 24.0, 3.0), Color(INK, 0.12))
		draw_rect(Rect2(at.x + 12.0, at.y + tall - 10.0, (wide - 24.0) * clampf(float(todo["share"]), 0.0, 1.0), 3.0), GOLD)

func _modes(s: Vector2) -> void:
	buttons.clear()
	if not building:
		# Going about: what there is to take up or open, each with its key.
		var row := [["Build", "B", "build"], ["Make", "Tab", "make"], ["Map", "M", "map"], ["Clothes", "O", "clothes"]]
		var long := 0.0
		for b: Array in row:
			long += words.get_string_size(b[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + words.get_string_size(b[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x + 36.0
		var x := s.x * 0.5 - long * 0.5
		for b: Array in row:
			x += _button(Vector2(x, s.y - 46.0 - (68.0 if not bag.is_empty() else 0.0)), b[0], b[1], b[2], false)
		return
	# Building: what can be taken in hand, along the bottom. The one in hand is lit and named.
	var n := slots.size()
	var wide := n * (SLOT + 6.0) - 6.0
	var at := Vector2(s.x * 0.5 - wide * 0.5, s.y - SLOT - 18.0)
	draw_rect(Rect2(at - Vector2(8.0, 8.0), Vector2(wide + 16.0, SLOT + 16.0)), PANEL)
	for k in n:
		var e: Array = slots[k]
		var r := Rect2(at + Vector2(k * (SLOT + 6.0), 0.0), Vector2(SLOT, SLOT))
		var on := k == slot
		var none: bool = e[1] == 0
		draw_rect(r, Color(0.13, 0.14, 0.15, 1.0))
		if pictures.has(e[2]):
			draw_texture_rect_region(pictures[e[2]], r.grow(-3.0), Rect2(0.0, 0.0, 300.0, 300.0), Color(1.0, 1.0, 1.0, 0.35 if none else 1.0))
		else:
			_tool_picture(r, e[3], GOLD if on else INK)
		draw_rect(r, GOLD if on else Color(INK, 0.16), false, 2.0 if on else 1.0)
		# Its key, and how many there are of it.
		draw_rect(Rect2(r.position, Vector2(16.0, 16.0)), Color(0.05, 0.06, 0.07, 0.85))
		draw_string(words, r.position + Vector2(0.0, 12.0), str(k + 1), HORIZONTAL_ALIGNMENT_CENTER, 16.0, 11, INK)
		if e[1] >= 0:
			var many := str(e[1])
			var w := words.get_string_size(many, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 8.0
			draw_rect(Rect2(r.end - Vector2(w, 18.0), Vector2(w, 18.0)), Color(0.05, 0.06, 0.07, 0.85))
			draw_string(words, r.end - Vector2(w - 4.0, 4.0), many, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.9, 0.35, 0.3) if none else INK)
		buttons.append([r, "slot:%d" % k])
	# Over it: what is in hand and what a click does. To its sides: out of build mode, and a castle.
	if hint != "" and not making_open:
		var long := words.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 24.0
		draw_rect(Rect2(s.x * 0.5 - long * 0.5, at.y - 42.0, long, 26.0), PANEL)
		_text(Vector2(0.0, at.y - 24.0), hint, 13, INK, HORIZONTAL_ALIGNMENT_CENTER, s.x)
	_button(Vector2(at.x - 96.0, at.y + SLOT - 28.0), "Done", "B", "normal", false)
	_button(Vector2(at.x + wide + 16.0, at.y + SLOT - 28.0), "Castle", "F9", "castle", false)
	draw_rect(Rect2(at.x - 98.0, at.y - 2.0, 90.0, 22.0), PANEL)
	_text(Vector2(at.x - 98.0, at.y + 14.0), "reach %.1f  [ ]" % reach, 12, INK, HORIZONTAL_ALIGNMENT_CENTER, 90.0)
	# By the crosshair: what would be struck, and how far through hard ground the pick is.
	var c := s * 0.5
	if aimed_at != "":
		_text(c + Vector2(18.0, 5.0), aimed_at, 12, Color(INK, 0.8))
	if work_for > 0.0:
		draw_arc(c, 15.0, 0.0, TAU, 40, Color(0.05, 0.06, 0.07, 0.6), 4.0, true)
		draw_arc(c, 15.0, -PI * 0.5, -PI * 0.5 + TAU * clampf(work, 0.0, 1.0), 40, GOLD, 3.0, true)

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	words = ThemeDB.fallback_font

func _process(delta: float) -> void:
	learned_for = maxf(learned_for - delta, 0.0)
	work_for = maxf(work_for - delta, 0.0)
	gained_for = maxf(gained_for - delta, 0.0)
	for line: Dictionary in talk:
		line["age"] += delta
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
	# How they are: bottom left, health over wind (and air, under water).
	var at := Vector2(18.0, s.y - 66.0)
	draw_rect(Rect2(at, Vector2(214.0, 48.0)), PANEL)
	draw_rect(Rect2(at + Vector2(10.0, 10.0), Vector2(194.0, 12.0)), Color(INK, 0.1))
	draw_rect(Rect2(at + Vector2(10.0, 10.0), Vector2(194.0 * clampf(health / 100.0, 0.0, 1.0), 12.0)), HEALTH)
	draw_string(words, at + Vector2(10.0, 20.5), "%d" % ceili(health), HORIZONTAL_ALIGNMENT_RIGHT, 190.0, 11, INK)
	draw_rect(Rect2(at + Vector2(10.0, 27.0), Vector2(194.0, 6.0)), Color(INK, 0.1))
	draw_rect(Rect2(at + Vector2(10.0, 27.0), Vector2(194.0 * clampf(wind / 100.0, 0.0, 1.0), 6.0)), WIND)
	if breath < 99.5:
		draw_rect(Rect2(at + Vector2(10.0, 37.0), Vector2(194.0, 5.0)), Color(INK, 0.1))
		draw_rect(Rect2(at + Vector2(10.0, 37.0), Vector2(194.0 * clampf(breath / 100.0, 0.0, 1.0), 5.0)), BREATH)
	# Where and when: bottom right.
	draw_rect(Rect2(s.x - 232.0, s.y - 66.0, 214.0, 48.0), PANEL)
	_text(Vector2(s.x - 328.0, s.y - 46.0), hour, 16, INK, HORIZONTAL_ALIGNMENT_RIGHT, 300.0)
	_text(Vector2(s.x - 222.0, s.y - 46.0), sky, 11, DIM)
	_text(Vector2(s.x - 328.0, s.y - 27.0), where, 11, DIM, HORIZONTAL_ALIGNMENT_RIGHT, 300.0)
	# What lies under their feet, to a miner who can feel it: over the clock.
	if under != "":
		var u := Vector2(s.x - 232.0, s.y - 100.0)
		draw_rect(Rect2(u, Vector2(214.0, 28.0)), PANEL)
		_text(u + Vector2(10.0, 18.0), "Below", 11, DIM)
		_text(u + Vector2(10.0, 18.0), under, 12, GOLD, HORIZONTAL_ALIGNMENT_RIGHT, 194.0)
	# The skill being worked at, over that: its level, and how far to the next.
	if gained_for > 0.0 and not gained.is_empty():
		var fade := clampf(gained_for, 0.0, 1.0)
		var g := Vector2(s.x - 232.0, s.y - (134.0 if under != "" else 100.0))
		draw_rect(Rect2(g, Vector2(214.0, 28.0)), Color(PANEL, PANEL.a * fade))
		_text(g + Vector2(10.0, 15.0), gained["name"], 12, Color(INK, fade))
		_text(g + Vector2(10.0, 15.0), "level %d" % gained["level"], 12, Color(GOLD, fade), HORIZONTAL_ALIGNMENT_RIGHT, 194.0)
		draw_rect(Rect2(g + Vector2(10.0, 20.0), Vector2(194.0, 3.0)), Color(INK, 0.12 * fade))
		draw_rect(Rect2(g + Vector2(10.0, 20.0), Vector2(194.0 * float(gained["share"]), 3.0)), Color(GOLD, fade))
	# What is carried: a square for each, with its picture and how many. Along the bottom going about; in
	# build mode the middle is the tools', and it goes to the left, over how they are.
	if not bag.is_empty() and not (making_open and building):
		var each := 50.0
		var x := s.x * 0.5 - each * bag.size() * 0.5 + 3.0 if not building else 18.0
		var y := s.y - 62.0 if not building else s.y - 124.0
		for i in bag.size():
			var b: Dictionary = bag[i]
			var r := Rect2(x + i * each, y, 44.0, 44.0)
			draw_rect(r, Color(0.13, 0.14, 0.15, 0.92))
			var shown: String = b.get("picture", "")
			if pictures.has(shown):
				draw_texture_rect_region(pictures[shown], r.grow(-2.0), Rect2(0.0, 0.0, 300.0, 300.0))
			elif shown == "tool":
				_thing_picture(r, b["name"], INK)
			else:
				# (An ore or a coin: a lump of its colour.)
				var c := r.get_center() - Vector2(0.0, 3.0)
				draw_colored_polygon(PackedVector2Array([c + Vector2(-11.0, 4.0), c + Vector2(-6.0, -8.0), c + Vector2(5.0, -10.0), c + Vector2(12.0, -1.0), c + Vector2(7.0, 9.0), c + Vector2(-5.0, 10.0)]), b["colour"])
				draw_colored_polygon(PackedVector2Array([c + Vector2(-6.0, -8.0), c + Vector2(5.0, -10.0), c + Vector2(1.0, 0.0)]), (b["colour"] as Color).lightened(0.25))
			draw_rect(r, Color(INK, 0.16), false, 1.0)
			if b.has("left"):
				# A made thing: how much is left in it.
				draw_rect(Rect2(r.position + Vector2(4.0, 37.0), Vector2(36.0, 3.0)), Color(0.05, 0.06, 0.07, 0.85))
				draw_rect(Rect2(r.position + Vector2(4.0, 37.0), Vector2(36.0 * float(b["left"]), 3.0)), GOLD)
			else:
				var many := str(b["count"])
				var w := words.get_string_size(many, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 6.0
				draw_rect(Rect2(r.end - Vector2(w, 16.0), Vector2(w, 16.0)), Color(0.05, 0.06, 0.07, 0.85))
				draw_string(words, r.end - Vector2(w - 3.0, 4.0), many, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, INK)
			_text(Vector2(r.position.x - 6.0, r.position.y - 4.0), b["name"], 10, DIM, HORIZONTAL_ALIGNMENT_CENTER, 56.0)
		if worth > 0 and not building:
			_text(Vector2(x + each * bag.size() + 4.0, y + 28.0), "worth %d" % worth, 11, DIM)
	_talk(s)
	_next(s)
	_modes(s)
	if making_open:
		_making(s)
	if learned_for > 0.0 and not making_open:
		var fade := clampf(learned_for, 0.0, 1.0)
		_text(Vector2(0.0, 118.0), learned_head, 12, Color(DIM, DIM.a * fade), HORIZONTAL_ALIGNMENT_CENTER, s.x)
		_text(Vector2(0.0, 144.0), learned, 22, Color(INK, fade), HORIZONTAL_ALIGNMENT_CENTER, s.x)
	if warning != "":
		_text(Vector2(0.0, 74.0), warning, 15, Color(1.0, 0.82, 0.45), HORIZONTAL_ALIGNMENT_CENTER, s.x)
	if dark > 0.0:
		draw_rect(Rect2(Vector2.ZERO, s), Color(0.0, 0.0, 0.0, clampf(dark, 0.0, 1.0)))

const TALK_SHOWN := 14.0    # seconds a thing said stays up, unless the line to say more is open

func _talk(s: Vector2) -> void:
	# Who is here: top right, in a joined world.
	if not here.is_empty():
		var tall := 30.0 + 18.0 * here.size()
		var at := Vector2(s.x - 232.0, here_from)
		draw_rect(Rect2(at, Vector2(214.0, tall)), PANEL)
		_text(at + Vector2(10.0, 19.0), "Here", 13, INK)
		_text(at + Vector2(10.0, 19.0), str(here.size()), 13, GOLD, HORIZONTAL_ALIGNMENT_RIGHT, 194.0)
		for i in here.size():
			_text(at + Vector2(10.0, 40.0 + 18.0 * i), here[i], 12, INK if i == 0 else DIM)
		if talk.is_empty() and not typing:
			_text(at + Vector2(10.0, tall + 16.0), "Enter: say something", 11, DIM)
	# What has been said: up from over the line it is typed on, the newest lowest. Each fades after a while.
	if making_open:
		return
	var y := s.y - 180.0
	var shown := 0
	for i in range(talk.size() - 1, -1, -1):
		var line: Dictionary = talk[i]
		var fade := 1.0 if typing else clampf(TALK_SHOWN - float(line["age"]), 0.0, 1.0)
		if fade <= 0.0 or shown >= (12 if typing else 6):
			break
		var said: String = "%s:  %s" % [line["who"], line["words"]]
		var tall := words.get_multiline_string_size(said, HORIZONTAL_ALIGNMENT_LEFT, 400.0, 13).y
		y -= tall + 6.0
		draw_rect(Rect2(18.0, y - 3.0, 420.0, tall + 6.0), Color(PANEL, PANEL.a * 0.8 * fade))
		draw_multiline_string(words, Vector2(28.0, y + 13.0), said, HORIZONTAL_ALIGNMENT_LEFT, 400.0, 13, -1, Color(INK, fade))
		# (Who said it, over its own beginning in gold.)
		draw_string(words, Vector2(28.0, y + 13.0), "%s:" % line["who"], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(GOLD, fade))
		shown += 1

const ROW_KEYS := ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "="]

func _making(s: Vector2) -> void:
	# What can be made, down the left: a row for each thing, pressed with the mouse or by its key. Beside it,
	# what one is good at and what is known.
	var wide := 408.0
	var row := 40.0
	var tall := 38.0 + row * making.size() + 6.0
	var at := Vector2(18.0, maxf((s.y - tall) * 0.5 - 10.0, 84.0))
	draw_rect(Rect2(at, Vector2(wide, tall)), WINDOW)
	_text(at + Vector2(12.0, 23.0), making_title, 15, INK)
	_text(at + Vector2(12.0, 23.0), making_close, 11, DIM, HORIZONTAL_ALIGNMENT_RIGHT, wide - 24.0)
	draw_line(at + Vector2(0.0, 33.0), at + Vector2(wide, 33.0), Color(INK, 0.12), 1.0)
	var y := at.y + 38.0
	var over := get_local_mouse_position()
	for i in making.size():
		var m: Dictionary = making[i]
		var can: bool = m["can"]
		var r := Rect2(at.x + 4.0, y, wide - 8.0, row - 1.0)
		if can and r.has_point(over) and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			draw_rect(r, Color(INK, 0.08))
		var ink := INK if can else DIM
		# Its key, then its picture.
		var chip := Rect2(at.x + 10.0, y + 10.0, 18.0, 18.0)
		draw_rect(chip, GOLD if can else Color(INK, 0.1))
		draw_string(words, chip.position + Vector2(0.0, 13.0), ROW_KEYS[i] if i < ROW_KEYS.size() else "", HORIZONTAL_ALIGNMENT_CENTER, 18.0, 12, Color(0.05, 0.06, 0.07) if can else DIM)
		var x := at.x + 38.0
		var shown: String = m.get("picture", "")
		if shown != "":
			var pr := Rect2(x, y + 3.0, 32.0, 32.0)
			draw_rect(pr, Color(0.13, 0.14, 0.15))
			if pictures.has(shown):
				draw_texture_rect_region(pictures[shown], pr.grow(-2.0), Rect2(0.0, 0.0, 300.0, 300.0), Color(1.0, 1.0, 1.0, 1.0 if can else 0.4))
			else:
				_thing_picture(pr, (m["name"] as String).to_lower(), ink)
			x += 40.0
		_text(Vector2(x, y + 16.0), m["name"], 14, ink)
		_text(Vector2(x, y + 16.0), m["needs"], 12, DIM, HORIZONTAL_ALIGNMENT_RIGHT, at.x + wide - 12.0 - x)
		_text(Vector2(x, y + 32.0), m["why"] if m["why"] != "" else m["what"], 11, Color(1.0, 0.82, 0.45, 0.85) if m["why"] != "" and m["known"] else DIM)
		buttons.append([r, "row:%d" % i])
		y += row
	var side := Vector2(at.x + wide + 8.0, at.y)
	if making_title != "Making":
		# With the trader: the purse, and what there is to sell.
		var rows: Array = bag.filter(func(b: Dictionary) -> bool: return b.get("picture", "") != "tool")
		draw_rect(Rect2(side, Vector2(220.0, 44.0 + 24.0 * maxi(rows.size(), 1))), WINDOW)
		_text(side + Vector2(12.0, 23.0), "You carry", 15, INK)
		draw_line(side + Vector2(0.0, 33.0), side + Vector2(220.0, 33.0), Color(INK, 0.12), 1.0)
		y = side.y + 40.0
		if rows.is_empty():
			_text(Vector2(side.x + 12.0, y + 14.0), "nothing to sell", 12, DIM)
		for b: Dictionary in rows:
			draw_rect(Rect2(side.x + 12.0, y + 4.0, 12.0, 12.0), b["colour"])
			_text(Vector2(side.x + 32.0, y + 15.0), (b["name"] as String).capitalize(), 13, GOLD if b["name"] == "coin" else INK)
			_text(Vector2(side.x + 32.0, y + 15.0), str(b["count"]), 13, GOLD if b["name"] == "coin" else INK, HORIZONTAL_ALIGNMENT_RIGHT, 176.0)
			y += 24.0
		return
	if knows.is_empty() and skills.is_empty():
		return
	# Beside it: skills, each its level and how far to the next; then what is known, and how the rest is learned.
	var high := 38.0 + 46.0 * skills.size() + 34.0
	for k: Dictionary in knows:
		high += 22.0 if k["known"] else 36.0
	draw_rect(Rect2(side, Vector2(286.0, high + 6.0)), WINDOW)
	_text(side + Vector2(12.0, 23.0), "Skills", 15, INK)
	draw_line(side + Vector2(0.0, 33.0), side + Vector2(286.0, 33.0), Color(INK, 0.12), 1.0)
	y = side.y + 40.0
	for k: Dictionary in skills:
		_text(Vector2(side.x + 12.0, y + 12.0), k["name"], 13, INK)
		_text(Vector2(side.x + 12.0, y + 12.0), "level %d" % k["level"], 12, GOLD, HORIZONTAL_ALIGNMENT_RIGHT, 262.0)
		draw_rect(Rect2(side.x + 12.0, y + 18.0, 262.0, 5.0), Color(INK, 0.12))
		draw_rect(Rect2(side.x + 12.0, y + 18.0, 262.0 * float(k["share"]), 5.0), GOLD)
		_text(Vector2(side.x + 12.0, y + 37.0), k["gives"], 11, DIM)
		y += 46.0
	y += 6.0
	_text(Vector2(side.x + 12.0, y + 12.0), "Known", 15, INK)
	y += 24.0
	for k: Dictionary in knows:
		_text(Vector2(side.x + 12.0, y + 10.0), k["name"], 12, INK if k["known"] else DIM)
		if not k["known"]:
			var how: String = k["how"]
			_text(Vector2(side.x + 12.0, y + 25.0), how if how.length() <= 46 else how.substr(0, 45) + "…", 11, DIM)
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
