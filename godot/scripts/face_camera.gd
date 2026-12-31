class_name FaceCamera
extends Control
## The camera's picture with an oval to put a face in, and a button to take it: for a player's own face
## (`voxel_start.gd`, `scripts/face_from_photo.py`). `taken` gives the file the picture was written to; `left` is
## said when they go back without one.

signal taken(path: String)
signal left

const FRAME := Vector2(420.0, 525.0) # the picture as shown: four wide to five tall, as a face is
const DOTS := Vector2i(840, 1050)    # and as taken
const KEPT := "user://face_photo.png"

var ink := Color(0.93, 0.91, 0.86)
var dim := Color(0.62, 0.6, 0.56)
var gold := Color(0.85, 0.71, 0.36)
var field := Color(0.13, 0.14, 0.14)
var line := Color(0.26, 0.27, 0.27)

var feed: CameraFeed
var which := 0
var stage: SubViewport
var glass: ShaderMaterial
var note: Label
var take: Button
var still: Texture2D   # a picture to stand for the camera's (for trying this with no camera)

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var back := ColorRect.new()
	back.color = Color(0.05, 0.055, 0.055, 0.94)
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(back)
	var middle := CenterContainer.new()
	middle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(middle)
	var all := VBoxContainer.new()
	all.add_theme_constant_override("separation", 12)
	middle.add_child(all)
	var title := Label.new()
	title.text = "Your own face"
	title.add_theme_font_size_override("font_size", 22)
	title.add_theme_color_override("font_color", ink)
	all.add_child(title)
	# The camera's picture is drawn into a view of its own, at the size it is taken at: what is taken is what
	# was shown.
	stage = SubViewport.new()
	stage.size = DOTS
	stage.disable_3d = true
	stage.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(stage)
	var seen := ColorRect.new()
	seen.size = Vector2(DOTS)
	glass = ShaderMaterial.new()
	glass.shader = load("res://scripts/face_camera.gdshader")
	seen.material = glass
	stage.add_child(seen)
	var frame := PanelContainer.new()
	var box := StyleBoxFlat.new()
	box.bg_color = field
	box.border_color = line
	box.set_border_width_all(1)
	frame.add_theme_stylebox_override("panel", box)
	var shown := TextureRect.new()
	shown.custom_minimum_size = FRAME
	shown.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shown.stretch_mode = TextureRect.STRETCH_SCALE
	shown.texture = stage.get_texture()
	frame.add_child(shown)
	# The oval a face goes in: as big in the picture as the tool finds a face best, eyes on the line across it.
	var oval := Control.new()
	oval.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	oval.mouse_filter = Control.MOUSE_FILTER_IGNORE
	oval.clip_contents = true
	oval.draw.connect(func() -> void:
		var mid := FRAME * Vector2(0.5, 0.47)
		var across := FRAME.x * 0.31
		var around := PackedVector2Array()
		for k in 97:
			around.append(mid + Vector2(cos(k / 96.0 * TAU) * across, sin(k / 96.0 * TAU) * across * 1.36))
		# Dark outside it, so the eye goes to what is in it: a piece for each step round, out past the frame.
		for k in 96:
			var far_a := mid + (around[k] - mid) * 8.0
			var far_b := mid + (around[k + 1] - mid) * 8.0
			oval.draw_colored_polygon(PackedVector2Array([around[k], around[k + 1], far_b, far_a]), Color(0.0, 0.0, 0.0, 0.55))
		oval.draw_polyline(around, gold, 2.0, true)
		var eyes := mid.y - across * 0.2
		oval.draw_line(Vector2(mid.x - across * 0.62, eyes), Vector2(mid.x - across * 0.3, eyes), Color(gold, 0.7), 1.0)
		oval.draw_line(Vector2(mid.x + across * 0.3, eyes), Vector2(mid.x + across * 0.62, eyes), Color(gold, 0.7), 1.0))
	shown.add_child(oval)
	all.add_child(frame)
	note = Label.new()
	note.custom_minimum_size = Vector2(FRAME.x, 44.0)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override("font_size", 15)
	note.add_theme_color_override("font_color", dim)
	all.add_child(note)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	all.add_child(row)
	take = _button("Take it", true)
	take.pressed.connect(_take)
	row.add_child(take)
	var other := _button("Other camera", false)
	other.pressed.connect(func() -> void: _open(which + 1))
	row.add_child(other)
	var file := _button("A photo instead", false)
	file.pressed.connect(_ask_file)
	row.add_child(file)
	var back_out := _button("Back", false)
	back_out.pressed.connect(_leave)
	row.add_child(back_out)
	take.grab_focus()
	if still != null:
		_show_still()
		return
	note.text = "Looking for a camera..."
	CameraServer.monitoring_feeds = true
	for i in 40:
		if CameraServer.get_feed_count() > 0:
			break
		await get_tree().process_frame
	other.visible = CameraServer.get_feed_count() > 1
	_open(0)

func _button(text: String, main: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0.0, 38.0)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 16)
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		var s := StyleBoxFlat.new()
		s.bg_color = (gold if state != "hover" else gold.lightened(0.08)) if main else (field if state != "hover" else field.lightened(0.06))
		s.border_color = ink if state == "focus" else (gold if main else line)
		s.set_border_width_all(1)
		s.set_corner_radius_all(3)
		s.set_content_margin_all(8.0)
		b.add_theme_stylebox_override(state, s)
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(state, Color(0.1, 0.1, 0.1) if main else ink)
	return b

func _show_still() -> void:
	glass.set_shader_parameter("whole", still)
	glass.set_shader_parameter("kind", 1)
	_fit(Vector2(still.get_size()))
	note.text = "Put your face in the oval, eyes on the two marks. Look straight at the camera, in even light."

## How much of a picture `of` in size the frame shows: all of it one way, the middle of it the other.
func _fit(of: Vector2) -> void:
	var wide := (of.x / of.y) / (FRAME.x / FRAME.y)
	glass.set_shader_parameter("part", Vector2(1.0 / wide, 1.0) if wide > 1.0 else Vector2(1.0, wide))

func _open(k: int) -> void:
	if feed != null:
		feed.feed_is_active = false
		feed = null
	if CameraServer.get_feed_count() == 0:
		note.text = "No camera was found (or the game is not allowed to use it: see Privacy, Camera in the system's settings). A photo will do instead."
		take.disabled = true
		return
	which = k % CameraServer.get_feed_count()
	feed = CameraServer.get_feed(which)
	# (Some cameras want to be told how to send their picture before they will: the first way they offer.)
	if feed.get_formats().size() > 0:
		feed.set_format(0, {})
	feed.feed_is_active = true
	for pair: Array in [["whole", CameraServer.FEED_RGBA_IMAGE], ["light", CameraServer.FEED_Y_IMAGE], ["colour", CameraServer.FEED_CBCR_IMAGE]]:
		var t := CameraTexture.new()
		t.camera_feed_id = feed.get_id()
		t.which_feed = pair[1]
		glass.set_shader_parameter(pair[0], t)
	take.disabled = false
	note.text = "Put your face in the oval, eyes on the two marks. Look straight at the camera, in even light."

func _process(_delta: float) -> void:
	if feed == null:
		return
	# What kind of picture it sends, and its shape, are known only once it is sending.
	glass.set_shader_parameter("kind", 1 if feed.get_datatype() <= CameraFeed.FEED_RGB else 2)
	var t := glass.get_shader_parameter("whole" if feed.get_datatype() <= CameraFeed.FEED_RGB else "light") as Texture2D
	if t != null and t.get_width() > 1:
		_fit(Vector2(t.get_size()))

## The picture as it is this moment, the right way round, written where the tool will read it.
func _take() -> void:
	glass.set_shader_parameter("glass", false)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var picture := stage.get_texture().get_image()
	glass.set_shader_parameter("glass", true)
	picture.save_png(KEPT)
	_shut()
	taken.emit(ProjectSettings.globalize_path(KEPT))

func _ask_file() -> void:
	var ask := FileDialog.new()
	ask.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	ask.access = FileDialog.ACCESS_FILESYSTEM
	ask.use_native_dialog = true
	ask.filters = PackedStringArray(["*.jpg, *.jpeg, *.png, *.webp, *.heic ; Photographs"])
	ask.file_selected.connect(func(path: String) -> void:
		_shut()
		taken.emit(path))
	add_child(ask)
	ask.popup_centered(Vector2i(800, 560))

func _leave() -> void:
	_shut()
	left.emit()

func _shut() -> void:
	if feed != null:
		feed.feed_is_active = false
		feed = null
	CameraServer.monitoring_feeds = false

func _exit_tree() -> void:
	_shut()

func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		_leave()
		get_viewport().set_input_as_handled()
