extends Control
## The first screen of the packaged game: play alone, or give a server to join. Started with `-- --join HOST`
## (or `--alone`) it is passed over. The server last joined is kept in user://voxel.server, and who the player
## is to look at (a name, and a look: `TerrainFigure.pack`) in user://voxel.me.

const INK := Color(0.93, 0.93, 0.90)
const DIM := Color(0.93, 0.93, 0.90, 0.6)
const BACK := Color(0.07, 0.08, 0.08)
const FIELD := Color(0.12, 0.13, 0.13)
const LINE := Color(0.93, 0.93, 0.90, 0.22)
const GOLD := Color(0.85, 0.72, 0.36)
const KEPT := "user://voxel.server"
## The server offered when none was ever joined from here and the package names none (a run from the checkout).
const USUAL := "voxel.apps.fintonlabs.com:7777"
const ME := "user://voxel.me"
const NAME_MOST := 20 # bytes: `voxel_net::msg::NAME_MOST`

var called: LineEdit
var chosen := {} # what they look like, choice by choice (`TerrainFigure.CHOICES`): packed into four bytes to travel
var stage: SubViewport
var stood: TerrainFigure
var swatches := {} # which choice -> its buttons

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
	# Behind everything, the country's own map: faint, feathered to the dark at the edges, coming in as the
	# screen opens.
	land = TextureRect.new()
	land.texture = load("res://ui/island.jpg")
	land.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	land.stretch_mode = TextureRect.STRETCH_SCALE
	land.mouse_filter = Control.MOUSE_FILTER_IGNORE
	land.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	land.material = ShaderMaterial.new()
	(land.material as ShaderMaterial).shader = load("res://scripts/start_backdrop.gdshader")
	add_child(land)
	create_tween().tween_method(func(v: float) -> void: (land.material as ShaderMaterial).set_shader_parameter("shown", v), 0.0, 1.0, 1.4).set_ease(Tween.EASE_OUT)
	_load_me()
	own_face = TerrainFigure.face_of(TerrainFigure.FACE_KEPT)
	# The player, the height of the screen, in the middle of it; what is asked at the left, what may be chosen
	# at the right.
	var choices := _who()
	var edges := MarginContainer.new()
	edges.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	edges.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right"]:
		edges.add_theme_constant_override("margin_" + side, 44)
	for side in ["top", "bottom"]:
		edges.add_theme_constant_override("margin_" + side, 40)
	add_child(edges)
	var sides := HBoxContainer.new()
	sides.mouse_filter = Control.MOUSE_FILTER_IGNORE
	edges.add_child(sides)
	var form := VBoxContainer.new()
	form.custom_minimum_size = Vector2(280.0, 0.0)
	form.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	form.add_theme_constant_override("separation", 12)
	sides.add_child(form)
	between = Control.new()
	between.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	between.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sides.add_child(between)
	choices.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sides.add_child(choices)
	var title := Label.new()
	title.text = "mmo-world"
	title.add_theme_font_size_override("font_size", 44)
	title.add_theme_color_override("font_color", INK)
	form.add_child(title)
	form.add_child(_gap(8.0))
	form.add_child(_label("Name"))
	called = LineEdit.new()
	called.placeholder_text = "what others see over your head"
	called.text = kept_name
	called.max_length = NAME_MOST
	called.custom_minimum_size = Vector2(0.0, 40.0)
	called.add_theme_color_override("font_color", INK)
	called.add_theme_color_override("font_placeholder_color", Color(INK, 0.35))
	called.add_theme_color_override("caret_color", INK)
	called.add_theme_stylebox_override("normal", _box(FIELD, LINE))
	called.add_theme_stylebox_override("focus", _box(FIELD, GOLD))
	form.add_child(called)
	form.add_child(_gap(4.0))
	var alone := _button("Play alone", true)
	alone.pressed.connect(func() -> void: _start(""))
	form.add_child(alone)
	form.add_child(_gap(12.0))
	form.add_child(_label("Server"))
	server = LineEdit.new()
	server.placeholder_text = "address, or address:port"
	server.text = FileAccess.get_file_as_string(KEPT).strip_edges() if FileAccess.file_exists(KEPT) else (FileAccess.get_file_as_string("res://default_server.txt").strip_edges() if FileAccess.file_exists("res://default_server.txt") else USUAL)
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
	about.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 16)
	about.position.y -= 44.0
	(called if called.text == "" else (server if server.text == "" else alone)).grab_focus()

var kept_name := ""

func _load_me() -> void:
	var was: Variant = JSON.parse_string(FileAccess.get_file_as_string(ME)) if FileAccess.file_exists(ME) else null
	if was is Dictionary:
		kept_name = String(was.get("name", ""))
		# (A look kept before people were as they are now meant something else by its bytes: they choose again.)
		var l: Variant = was.get("look", [])
		# (And one kept when there were five beards is read as it was packed.)
		if l is Array and l.size() == 8 and int(was.get("pieces", 0)) in [5, 6]:
			chosen = TerrainFigure.unpack(PackedByteArray(l), {"beard": 5} if int(was["pieces"]) == 5 else {})
	if chosen.is_empty():
		chosen = TerrainFigure.anybody(randi(), true)

func _save_me() -> void:
	var f := FileAccess.open(ME, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"name": _name(), "look": Array(TerrainFigure.pack(chosen)), "pieces": 6}))
		f.close()

## The name as it will be shown: no longer than the server takes, cut between letters.
func _name() -> String:
	var n := called.text.strip_edges()
	while n.to_utf8_buffer().size() > NAME_MOST:
		n = n.left(n.length() - 1)
	return n

func _label(words: String) -> Label:
	var label := Label.new()
	label.text = words
	label.add_theme_color_override("font_color", DIM)
	label.add_theme_font_size_override("font_size", 15)
	return label

## The player as others will see them, and beside it what may be chosen: nobody is a kind of person here, only
## what they put on. What they can do is what they have learned.
func _who() -> Control:
	# The figure is drawn dot for dot of the screen, whatever the window is stretched to (`_process` keeps it so):
	# drawn at the size of its frame in the layout, it was a third of the screen's sharpness in a full window.
	shown = TextureRect.new()
	shown.anchor_top = 0.0
	shown.anchor_bottom = 1.0
	shown.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shown.stretch_mode = TextureRect.STRETCH_SCALE
	stage = SubViewport.new()
	stage.own_world_3d = true
	stage.msaa_3d = Viewport.MSAA_4X
	stage.size = Vector2i(SHOWN)
	stage.transparent_bg = true
	stage.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	stage.positional_shadow_atlas_size = 4096
	add_child(stage)
	# Soft-edged shadows here, where one figure is all there is to draw: the game sets its own as it starts.
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_HIGH)
	shown.texture = stage.get_texture()
	# Dragged with the mouse, they turn: whole or close up (two fingers across a trackpad too).
	shown.mouse_filter = Control.MOUSE_FILTER_STOP
	shown.mouse_default_cursor_shape = Control.CURSOR_DRAG
	shown.tooltip_text = "Drag to turn them"
	shown.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			facing += event.relative.x * 0.012
			turned = facing
		elif event is InputEventPanGesture:
			facing -= event.delta.x * 0.06
			turned = facing)
	add_child(shown)
	var turns := HBoxContainer.new()
	turns.add_theme_constant_override("separation", 6)
	turns.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	turns.grow_horizontal = Control.GROW_DIRECTION_BOTH
	turns.grow_vertical = Control.GROW_DIRECTION_BEGIN
	turns.offset_bottom = -18.0
	turns.custom_minimum_size = Vector2(420.0, 0.0)
	add_child(turns)
	turns_row = turns
	var round := _button("Turn round", false)
	round.custom_minimum_size = Vector2(0.0, 30.0)
	round.add_theme_font_size_override("font_size", 15)
	round.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	round.pressed.connect(func() -> void: facing += PI * 0.5)
	turns.add_child(round)
	var other := _button("Somebody else", false)
	other.custom_minimum_size = Vector2(0.0, 30.0)
	other.add_theme_font_size_override("font_size", 15)
	other.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	other.tooltip_text = "A look taken at random"
	other.pressed.connect(func() -> void:
		chosen = TerrainFigure.anybody(randi(), true)
		_stand())
	turns.add_child(other)
	var nearer := _button("Closer", false)
	nearer.custom_minimum_size = Vector2(0.0, 30.0)
	nearer.add_theme_font_size_override("font_size", 15)
	nearer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nearer.tooltip_text = "The face, or the whole of them"
	nearer.pressed.connect(func() -> void: close = not close)
	turns.add_child(nearer)
	# How they stand while they are looked at: a few ways, one after another.
	var stance := _button("Pose", false)
	stance.custom_minimum_size = Vector2(0.0, 30.0)
	stance.add_theme_font_size_override("font_size", 15)
	stance.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stance.tooltip_text = "They shift of themselves every few seconds: this moves them on now"
	stance.pressed.connect(_next_pose)
	turns.add_child(stance)
	closer = nearer
	eye = Camera3D.new()
	eye.position = WHOLE
	eye.fov = 32.0
	stage.add_child(eye)
	# Lit as a sitter is: one light from the front and above that throws shadows, a weaker one from the other
	# side to open them, and one from behind that draws the edge of the head and shoulders off the dark.
	for light: Array in [[Vector3(-32.0, 34.0, 0.0), 1.25, Color(1.0, 0.96, 0.9), true],
			[Vector3(-12.0, -55.0, 0.0), 0.38, Color(0.8, 0.86, 1.0), false],
			[Vector3(-28.0, 158.0, 0.0), 0.9, Color(1.0, 0.94, 0.86), false]]:
		var sun := DirectionalLight3D.new()
		sun.rotation_degrees = light[0]
		sun.light_energy = light[1]
		sun.light_color = light[2]
		sun.shadow_enabled = light[3]
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		sun.directional_shadow_max_distance = 8.0
		sun.shadow_bias = 0.03
		sun.shadow_normal_bias = 1.2
		sun.shadow_blur = 1.6
		stage.add_child(sun)
	var air := WorldEnvironment.new()
	air.environment = Environment.new()
	air.environment.background_mode = Environment.BG_CLEAR_COLOR
	air.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	air.environment.ambient_light_color = Color(0.72, 0.72, 0.76)
	air.environment.ambient_light_energy = 0.5
	air.environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	stage.add_child(air)
	# The choices in two leaves, the person and what they wear: one shown at a time, by the two words over them.
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 14)
	right.custom_minimum_size = Vector2(556.0, 0.0)
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 18)
	right.add_child(tabs)
	# What a newcomer may have: the plain things. The rest of what there is to wear is come by in the world.
	var named := func(list: Array, at := 1) -> Array: return list.map(func(row: Array) -> String: return row[at])
	var mine := func(list: Array) -> Array:
		var which: Array = []
		for k in list.size():
			if list[k][4]:
				which.append(k)
		return which
	var plain := range(TerrainFigure.DYES_PLAIN)
	var leaves := {"Person": [["Body", "body", ["Man", "Woman"]], ["Height", "height", ["Short", "Shortish", "Middling", "Tallish", "Tall"]],
			["Build", "build", ["Slight", "Lean", "Middling", "Sturdy", "Broad"]], ["Age", "age", ["Young", "Middle years", "Old"]],
			["Face", "face", ["First", "Second", "Third", "Round", "Long", "Strong", "Fine", "Broad"]],
			["Skin", "skin", TerrainFigure.SKIN_SHOWN],
			["Eyes", "eyes", TerrainFigure.EYE_COLOURS], ["Beard", "beard", named.call(TerrainFigure.BEARDS)]],
		"Hair": [["Hair", "hair", named.call(TerrainFigure.HAIR_CUTS)], ["Colour", "hair_dye", TerrainFigure.HAIRS]],
		"Clothes": [["Top", "top", named.call(TerrainFigure.TOPS), mine.call(TerrainFigure.TOPS)],
			["Colour", "top_dye", TerrainFigure.DYES, plain],
			["Legs", "legs", named.call(TerrainFigure.LEGS), mine.call(TerrainFigure.LEGS)],
			["Colour", "legs_dye", TerrainFigure.DYES, plain],
			["Feet", "feet", named.call(TerrainFigure.FEET), mine.call(TerrainFigure.FEET)],
			["Head", "head", named.call(TerrainFigure.HEADS), mine.call(TerrainFigure.HEADS)],
			["Colour", "trim_dye", TerrainFigure.DYES, plain]]}
	var rows: GridContainer
	for leaf: String in leaves:
		rows = GridContainer.new()
		rows.columns = 2
		rows.add_theme_constant_override("h_separation", 14)
		rows.add_theme_constant_override("v_separation", 7)
		rows.visible = leaf == "Person"
		right.add_child(rows)
		var tab := Button.new()
		tab.text = leaf
		tab.flat = true
		tab.focus_mode = Control.FOCUS_ALL
		tab.add_theme_font_size_override("font_size", 18)
		tab.pressed.connect(_leaf.bind(leaf))
		tabs.add_child(tab)
		leafs[leaf] = [tab, rows]
		for row: Array in leaves[leaf]:
			rows.add_child(_label(row[0]))
			var line := HFlowContainer.new()
			line.custom_minimum_size = Vector2(478.0, 0.0)
			line.add_theme_constant_override("h_separation", 6)
			line.add_theme_constant_override("v_separation", 6)
			swatches[row[1]] = []
			for k: int in (row[3] if row.size() > 3 else range(row[2].size())):
				var b: Button
				if row[2][k] is Color:
					b = Button.new()
					b.custom_minimum_size = Vector2(32.0, 32.0)
					b.tooltip_text = "%s %d" % [row[0], k + 1]
					b.set_meta("colour", row[2][k])
				else:
					b = _button(row[2][k], false)
					b.custom_minimum_size = Vector2(76.0, 30.0)
					b.add_theme_font_size_override("font_size", 16)
				b.pressed.connect(_choose.bind(row[1], k))
				b.set_meta("k", k)
				line.add_child(b)
				swatches[row[1]].append(b)
			rows.add_child(line)
	# Their own face, from a photograph, over the one chosen: made by a tool that is beside the game only where
	# the game is run from its own source (`scripts/face_setup.sh`), so only there is it offered.
	if FileAccess.file_exists(_face_tool()):
		rows = leafs["Person"][1]
		rows.add_child(_label("Own face"))
		var faces := HFlowContainer.new()
		faces.custom_minimum_size = Vector2(478.0, 0.0)
		faces.add_theme_constant_override("h_separation", 6)
		var from := _button("Take a photo", false)
		from.custom_minimum_size = Vector2(130.0, 30.0)
		from.add_theme_font_size_override("font_size", 16)
		from.tooltip_text = "With this computer's camera, or from a photograph you have"
		from.pressed.connect(_ask_photo)
		faces.add_child(from)
		var none := _button("None", false)
		none.custom_minimum_size = Vector2(76.0, 30.0)
		none.add_theme_font_size_override("font_size", 16)
		none.pressed.connect(func() -> void:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(TerrainFigure.FACE_KEPT))
			own_face = null
			face_note.text = ""
			_stand())
		faces.add_child(none)
		face_note = Label.new()
		face_note.add_theme_font_size_override("font_size", 14)
		face_note.add_theme_color_override("font_color", DIM)
		faces.add_child(face_note)
		rows.add_child(faces)
	# And on the clothes' leaf, what goes over the rest: each worn or not.
	rows = leafs["Clothes"][1]
	rows.add_child(_label("Worn too"))
	var over := HFlowContainer.new()
	over.custom_minimum_size = Vector2(478.0, 0.0)
	over.add_theme_constant_override("h_separation", 6)
	over.add_theme_constant_override("v_separation", 6)
	for pair: Array in [["scarf", "Scarf"]]:
		var b := _button(pair[1], false)
		b.custom_minimum_size = Vector2(76.0, 30.0)
		b.add_theme_font_size_override("font_size", 16)
		b.toggle_mode = true
		b.pressed.connect(_choose.bind(pair[0], -1))
		over.add_child(b)
		swatches[pair[0]] = [b]
	rows.add_child(over)
	_leaf("Person")
	_stand()
	return right

var own_face: Texture2D   # their own face from a photograph, if they have given one
var face_note: Label

func _face_tool() -> String:
	return ProjectSettings.globalize_path("res://").path_join("../scripts/face_from_photo.sh").simplify_path()

## Asks for a photograph (the camera's picture with an oval to put a face in: `face_camera.gd`), and makes
## their face of it.
func _ask_photo() -> void:
	var ask := FaceCamera.new()
	ask.taken.connect(func(path: String) -> void:
		ask.queue_free()
		_face_from(path))
	ask.left.connect(ask.queue_free)
	add_child(ask)

func _face_from(photo: String) -> void:
	face_note.text = "Working..."
	await get_tree().process_frame
	await get_tree().process_frame
	var kept := ProjectSettings.globalize_path(TerrainFigure.FACE_KEPT)
	var said: Array = []
	var went := OS.execute(_face_tool(), [photo, kept], said, true)
	if went != 0:
		var why := "".join(said).strip_edges().split("\n")
		face_note.text = why[why.size() - 1].left(60) if why.size() > 0 else "It did not work"
		return
	own_face = TerrainFigure.face_of(TerrainFigure.FACE_KEPT)
	face_note.text = ""
	# The skin and the eyes nearest to those in the photograph: theirs to change after.
	var told: Variant = JSON.parse_string(FileAccess.get_file_as_string(kept.get_basename() + ".json"))
	if told is Dictionary:
		for pair: Array in [["skin", TerrainFigure.SKIN_SHOWN], ["eyes", TerrainFigure.EYE_COLOURS]]:
			if not told.has(pair[0]):
				continue
			var as_seen := Color(told[pair[0]][0], told[pair[0]][1], told[pair[0]][2])
			var best := 0
			var least := INF
			for k in pair[1].size():
				var c: Color = pair[1][k]
				# By its colour more than by how light it is: a photograph is lit as it happened to be.
				var off := Vector3(c.h - as_seen.h, (c.s - as_seen.s) * 0.7, (c.v - as_seen.v) * (0.9 if pair[0] == "skin" else 0.35)).length()
				if off < least:
					least = off
					best = k
			chosen[pair[0]] = best
		# Their hair: grey if it is (and they are then no longer young), else the nearest colour.
		if told.get("grey", false):
			chosen["hair_dye"] = 7
			chosen["age"] = maxi(chosen["age"], 1)
		elif told.has("hair"):
			var seen := Color(told["hair"][0], told["hair"][1], told["hair"][2])
			var nearest := 0
			for k in TerrainFigure.HAIRS.size():
				var c: Color = TerrainFigure.HAIRS[k]
				var n: Color = TerrainFigure.HAIRS[nearest]
				if k != 7 and k != 8 and Vector3(c.r - seen.r, c.g - seen.g, c.b - seen.b).length() < Vector3(n.r - seen.r, n.g - seen.g, n.b - seen.b).length():
					nearest = k
			chosen["hair_dye"] = nearest
		face_note.text = "Now set the hair, beard, age and build to match: they are most of a likeness."
		# And the head's shape nearest theirs.
		if told.has("face") and int(told["face"]) < TerrainFigure.FACE_SHAPES.size():
			chosen["face"] = int(told["face"])
	close = true
	_stand()

## The ways they may stand on this screen: what it is called, and the clip.
const POSES := [["Arms folded", "Idle_FoldArms"], ["Ready", "Idle"], ["At ease", "idle-listening"], ["Talking", "Idle_Talking"], ["Shaking off", "idle-shakeoff"]]
var pose := 0
var pose_for := 0.0 # how long they have stood so: after a while they shift of themselves
const POSE_LASTS := 7.0

## They shift to the next way of standing, easily.
func _next_pose() -> void:
	pose = (pose + 1) % POSES.size()
	pose_for = 0.0
	stood.stands = POSES[pose][1]
	stood._play(stood.stands, 1.0, 0.6)
var facing := 0.35
var turned := 0.35 # where they face now, on the way to `facing`
var close := false # looked at from near: the face
var eye: Camera3D
var shown: TextureRect
var land: TextureRect
var between: Control # the room between what is asked and what is chosen: the player stands in the middle of it
var turns_row: HBoxContainer
var closer: Button
const SHOWN := Vector2(300.0, 440.0)
const WHOLE := Vector3(0.0, 0.84, 4.05)
const FACE := Vector3(0.0, 1.6, 1.05)
## What is chosen with the face in view, and what with the whole of them.
const OF_FACE := ["age", "face", "skin", "eyes", "beard", "hair", "hair_dye", "patch", "scarf"]

func _process(delta: float) -> void:
	if stage == null or stood == null:
		return
	# Twice the screen's dots each way, and shown at half that: every strand of hair is cut out of its picture
	# hard-edged, and four dots to one is what softens it.
	# (The height of the screen, and as wide as a body with its arms a little out.)
	var tall := size.y
	var mid := between.global_position.x + between.size.x * 0.5 if between.size.x > 0.0 else size.x * 0.5
	shown.offset_left = mid - tall * 0.34
	shown.offset_right = mid + tall * 0.34 - size.x
	turns_row.position.x = mid - turns_row.size.x * 0.5
	shown.anchor_right = 1.0
	var as_shown := Vector2(tall * 0.68, tall)
	var by := get_viewport().get_screen_transform().get_scale() * 2.0
	by *= minf(1.0, 2600.0 / maxf(as_shown.y * by.y, 1.0))
	var dots := Vector2i((as_shown * by).round().clamp(SHOWN, SHOWN * 8.0))
	(land.material as ShaderMaterial).set_shader_parameter("cover", Vector2(minf(1.0, (size.x / size.y) / (2880.0 / 1676.0)), minf(1.0, (2880.0 / 1676.0) / (size.x / size.y))))
	if stage.size != dots:
		stage.size = dots
	pose_for += delta
	if pose_for > POSE_LASTS:
		_next_pose()
	var ease := 1.0 - exp(-delta * 9.0)
	turned = lerp_angle(turned, facing, ease)
	stood.rotation.y = PI + turned # (a figure faces away as made)
	# The face is looked at where this body's head is, short or tall.
	var to := WHOLE
	if close:
		var head: Vector3 = stood.bones.global_transform * stood.bones.get_bone_global_pose(stood.bones.find_bone("head")).origin
		to = Vector3(0.0, head.y + 0.06, FACE.z)
	eye.position = eye.position.lerp(to, ease)
	closer.text = "Whole" if close else "Closer"
var leafs := {} # each leaf of choices: the word over it, and its rows

## Shows one leaf of the choices, and marks its word.
func _leaf(which: String) -> void:
	for leaf: String in leafs:
		var on := leaf == which
		leafs[leaf][1].visible = on
		var tab: Button = leafs[leaf][0]
		var under := StyleBoxFlat.new()
		under.bg_color = Color(0, 0, 0, 0)
		under.border_color = GOLD if on else Color(0, 0, 0, 0)
		under.border_width_bottom = 2
		under.content_margin_bottom = 6.0
		for state in ["normal", "hover", "pressed", "focus"]:
			tab.add_theme_stylebox_override(state, under)
		for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			tab.add_theme_color_override(state, INK if on else DIM)

## One thing chosen: the `k`th of its row, or for a thing worn over the rest (`k` under 0), on if off and off if on.
func _choose(what: String, k: int) -> void:
	if k < 0:
		chosen[what] = 1 - int(chosen[what])
	else:
		chosen[what] = k
	close = what in OF_FACE
	_stand()

## Stands the figure up as chosen, and marks what is chosen.
func _stand() -> void:
	var before := stood
	# (Shown in a newcomer's clothes: what else they would wear goes on in the world, if it is theirs there.)
	var was := 0.0
	if before != null:
		was = before.clip_at()
	stood = TerrainFigure.new(1.8, Color(0.42, 0.36, 0.30), TerrainFigure.pack(TerrainFigure.allowed(chosen, 0)), true, own_face)
	stood.stands = POSES[pose][1]
	stood._play(stood.stands, 1.0)
	stood.rotation.y = PI + turned # (a figure faces away as made)
	stage.add_child(stood)
	stood.settle(was) # in the breath the one before was in
	if before != null:
		stage.remove_child(before)
		before.queue_free()
	for what: String in swatches:
		for k in swatches[what].size():
			var b: Button = swatches[what][k]
			var on: bool = int(chosen[what]) == (int(b.get_meta("k")) if b.has_meta("k") else 1)
			if b.has_meta("colour"):
				for state in ["normal", "hover", "pressed"]:
					var box := _box(b.get_meta("colour"), GOLD if on else LINE)
					box.set_border_width_all(2 if on else 1)
					b.add_theme_stylebox_override(state, box)
				b.add_theme_stylebox_override("focus", _box(Color(0, 0, 0, 0), INK))
			else:
				b.set_pressed_no_signal(false)
				for state in ["normal", "hover"]:
					b.add_theme_stylebox_override(state, _box(FIELD if state == "normal" else FIELD.lightened(0.06), GOLD if on else LINE))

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
	if called != null:
		_save_me()
		game.me_name = _name()
		game.me_look = TerrainFigure.pack(chosen)
	var tree := get_tree()
	tree.root.add_child(game)
	tree.current_scene = game
	queue_free()
