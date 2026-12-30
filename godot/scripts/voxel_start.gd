extends Control
## The first screen of the packaged game: play alone, or give a server to join. Started with `-- --join HOST`
## (or `--alone`) it is passed over. The server last joined is kept in user://voxel.server.

const INK := Color(0.93, 0.93, 0.90)
const DIM := Color(0.93, 0.93, 0.90, 0.6)
const BACK := Color(0.07, 0.08, 0.08)
const FIELD := Color(0.12, 0.13, 0.13)
const LINE := Color(0.93, 0.93, 0.90, 0.22)
const GOLD := Color(0.85, 0.72, 0.36)
const KEPT := "user://voxel.server"

var server: LineEdit
var wrong: Label
var about: PanelContainer

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if "--join" in args or "--alone" in args or "--square" in args:
		_start.call_deferred("")
		return
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var font: Font = load("res://fonts/Alegreya.ttf")
	var look := Theme.new()
	look.default_font = font
	look.default_font_size = 18
	theme = look
	var back := ColorRect.new()
	back.color = BACK
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(back)
	var middle := CenterContainer.new()
	middle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(middle)
	var form := VBoxContainer.new()
	form.custom_minimum_size = Vector2(380.0, 0.0)
	form.add_theme_constant_override("separation", 12)
	middle.add_child(form)
	var title := Label.new()
	title.text = "mmo-world"
	title.add_theme_font_size_override("font_size", 28)
	title.add_theme_color_override("font_color", INK)
	form.add_child(title)
	form.add_child(_gap(8.0))
	var alone := _button("Play alone", true)
	alone.pressed.connect(func() -> void: _start(""))
	form.add_child(alone)
	form.add_child(_gap(12.0))
	var label := Label.new()
	label.text = "Server"
	label.add_theme_color_override("font_color", DIM)
	label.add_theme_font_size_override("font_size", 15)
	form.add_child(label)
	server = LineEdit.new()
	server.placeholder_text = "address, or address:port"
	server.text = FileAccess.get_file_as_string(KEPT).strip_edges() if FileAccess.file_exists(KEPT) else FileAccess.get_file_as_string("res://default_server.txt").strip_edges()
	server.custom_minimum_size = Vector2(0.0, 40.0)
	server.add_theme_color_override("font_color", INK)
	server.add_theme_color_override("font_placeholder_color", Color(INK, 0.35))
	server.add_theme_color_override("caret_color", INK)
	server.add_theme_stylebox_override("normal", _box(FIELD, LINE))
	server.add_theme_stylebox_override("focus", _box(FIELD, GOLD))
	server.text_submitted.connect(func(_t: String) -> void: _join())
	form.add_child(server)
	var join := _button("Join", false)
	join.pressed.connect(_join)
	form.add_child(join)
	wrong = Label.new()
	wrong.add_theme_color_override("font_color", Color(0.86, 0.45, 0.38))
	wrong.add_theme_font_size_override("font_size", 15)
	form.add_child(wrong)

	# Who made it: a small button in the corner, and what it opens.
	var info := _button("i", false)
	info.tooltip_text = "About this game"
	info.custom_minimum_size = Vector2(32.0, 32.0)
	info.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	info.offset_left = -48.0
	info.offset_top = -48.0
	info.offset_right = -16.0
	info.offset_bottom = -16.0
	info.pressed.connect(func() -> void: about.visible = not about.visible)
	add_child(info)
	about = PanelContainer.new()
	about.add_theme_stylebox_override("panel", _box(FIELD, LINE, 14.0))
	about.visible = false
	var lines := VBoxContainer.new()
	lines.add_theme_constant_override("separation", 6)
	about.add_child(lines)
	var name := Label.new()
	var version := FileAccess.get_file_as_string("res://version.txt").strip_edges()
	name.text = title.text + ("  " + version if version != "" else "")
	name.add_theme_color_override("font_color", INK)
	lines.add_child(name)
	var made := LinkButton.new()
	made.text = "Made by FintonLabs"
	made.uri = "https://fintonlabs.com"
	made.add_theme_color_override("font_color", GOLD)
	lines.add_child(made)
	var close := _button("Close", false)
	close.pressed.connect(func() -> void: about.visible = false)
	lines.add_child(close)
	add_child(about)
	about.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	about.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	about.grow_vertical = Control.GROW_DIRECTION_BEGIN
	about.offset_right = -16.0
	about.offset_bottom = -60.0
	(server if server.text == "" else alone).grab_focus()

func _unhandled_key_input(event: InputEvent) -> void:
	if about != null and about.visible and event.is_action_pressed("ui_cancel"):
		about.visible = false

func _gap(high: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0.0, high)
	return c

func _box(fill: Color, edge: Color, pad := 10.0) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.bg_color = fill
	b.border_color = edge
	b.set_border_width_all(1)
	b.set_corner_radius_all(4)
	b.set_content_margin_all(pad)
	return b

func _button(words: String, main: bool) -> Button:
	var b := Button.new()
	b.text = words
	b.custom_minimum_size = Vector2(0.0, 40.0)
	b.add_theme_color_override("font_color", BACK if main else INK)
	b.add_theme_color_override("font_hover_color", BACK if main else INK)
	b.add_theme_color_override("font_pressed_color", BACK if main else INK)
	b.add_theme_color_override("font_focus_color", BACK if main else INK)
	b.add_theme_stylebox_override("normal", _box(GOLD if main else FIELD, GOLD if main else LINE))
	b.add_theme_stylebox_override("hover", _box(GOLD.lightened(0.12) if main else FIELD.lightened(0.06), GOLD if main else LINE))
	b.add_theme_stylebox_override("pressed", _box(GOLD.darkened(0.1) if main else FIELD.darkened(0.1), GOLD if main else LINE))
	b.add_theme_stylebox_override("focus", _box(Color(0, 0, 0, 0), INK))
	return b

func _join() -> void:
	var to := server.text.strip_edges()
	if to == "" or " " in to:
		wrong.text = "Give the server's address, like 192.168.1.20 or play.example.com:7870."
		return
	var f := FileAccess.open(KEPT, FileAccess.WRITE)
	if f != null:
		f.store_string(to)
		f.close()
	_start(to)

func _start(to: String) -> void:
	var game: Node = load("res://terrain_demo.tscn").instantiate()
	game.join_asked = to
	var tree := get_tree()
	tree.root.add_child(game)
	tree.current_scene = game
	queue_free()
