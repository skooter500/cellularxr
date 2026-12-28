extends Node3D
## GPU 3D cellular automaton — scene setup, real-time parameter UI and main loop.
## Rule notation: survive / birth / states / neighbourhood, e.g. "4/4/5/M".

const WORLD_SIZE := 10.0
const GRID_SIZES := [32, 48, 64, 96, 128, 160, 192, 256]


var sim: CAGpu
var mat: ShaderMaterial
var camera: OrbitCamera
var env: Environment
var bounds: MeshInstance3D
var scene_vp: SubViewport      # 3D scene, transparent background
var accum_vp: SubViewport      # never cleared: old frames persist and fade
var fade_rect: ColorRect       # background colour; its alpha = how fast old frames are overwritten
var bg_color := Color(0.035, 0.04, 0.06, 1.0)

var running := true
var audio: CAAudio
var _no_occ := OS.has_environment("CA_NO_OCC")  # benchmarking: disable empty-space skipping
var trail_seconds := 0.0   # 3D per-voxel persistence (0 = off)
var trail_opacity := 0.2
var steps_per_second := 15.0
var max_steps_per_frame := 8
var _accum := 0.0
var _rate_counter := 0
var _rate_timer := 0.0
var _measured_rate := 0.0

# UI references
var ui_root: Control
var info_label: Label
var rule_edit: LineEdit
var survive_edit: LineEdit
var birth_edit: LineEdit
var states_slider: HSlider
var nb_option: OptionButton
var preset_option: OptionButton
var size_option: OptionButton
var shape_option: OptionButton
var radius_slider: HSlider
var density_slider: HSlider
var pause_button: Button
var _vbox: VBoxContainer


func _ready() -> void:
	randomize()
	sim = CAGpu.new()
	_setup_scene()
	_build_ui()
	if not sim.is_valid():
		info_label.text = "ERROR: compute shaders need the Forward+ or Mobile renderer."
		return
	size_option.select(GRID_SIZES.find(96))
	var g := int(OS.get_environment("CA_GRID")) if OS.has_environment("CA_GRID") else 96
	size_option.select(GRID_SIZES.find(g))
	_set_grid_size(g)
	_apply_preset(int(OS.get_environment("CA_PRESET")) if OS.has_environment("CA_PRESET") else 0)
	if OS.has_environment("CA_TRAILS"):
		trail_seconds = float(OS.get_environment("CA_TRAILS"))
		_update_trail_params()
	if OS.has_environment("CA_PERSIST"):
		bg_color.a = 1.0 - float(OS.get_environment("CA_PERSIST"))
		_set_background(bg_color)
	# Store-art renders: hide the UI, pick the colour mode.
	if OS.has_environment("CA_NO_UI"):
		ui_root.visible = false
	if OS.has_environment("CA_DIST"):
		camera.distance = float(OS.get_environment("CA_DIST"))
		camera.auto_rotate = false
	if OS.has_environment("CA_YAW"):
		camera.yaw = float(OS.get_environment("CA_YAW"))
	if OS.has_environment("CA_NO_BOX"):
		bounds.visible = false
	if OS.has_environment("CA_COLOR"):
		mat.set_shader_parameter("color_mode", int(OS.get_environment("CA_COLOR")))


func _exit_tree() -> void:
	mat.set_shader_parameter("cells", null)
	mat.set_shader_parameter("trails", null)
	mat.set_shader_parameter("occupancy", null)
	sim.free_all()


# ---------------------------------------------------------------- scene

func _setup_scene() -> void:
	# 3D renders into scene_vp with a transparent background. accum_vp is never
	# cleared: each frame it draws the background colour (with its alpha) over the
	# previous frame, then the new 3D frame on top. Alpha 1 = normal; lower alpha
	# leaves fading trails like a vector / phosphor display.
	var win_size := get_viewport().get_visible_rect().size
	scene_vp = SubViewport.new()
	scene_vp.transparent_bg = true
	scene_vp.use_hdr_2d = true
	get_viewport().use_hdr_2d = true
	scene_vp.size = win_size
	scene_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(scene_vp)

	accum_vp = SubViewport.new()
	accum_vp.size = win_size
	accum_vp.use_hdr_2d = true   # float buffer so faint trails fade fully away
	accum_vp.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
	accum_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	accum_vp.disable_3d = true
	add_child(accum_vp)
	fade_rect = ColorRect.new()
	fade_rect.color = bg_color
	fade_rect.size = win_size
	accum_vp.add_child(fade_rect)
	var scene_rect := TextureRect.new()
	scene_rect.texture = scene_vp.get_texture()
	scene_rect.size = win_size
	accum_vp.add_child(scene_rect)

	var out_layer := CanvasLayer.new()
	out_layer.layer = -1
	add_child(out_layer)
	var out_rect := TextureRect.new()
	out_rect.texture = accum_vp.get_texture()
	out_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	out_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	out_layer.add_child(out_rect)
	get_viewport().size_changed.connect(_on_window_resized)

	env = Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.glow_enabled = false
	env.glow_intensity = 0.6
	env.glow_bloom = 0.1
	var we := WorldEnvironment.new()
	we.environment = env
	scene_vp.add_child(we)

	mat = ShaderMaterial.new()
	mat.shader = load("res://shaders/volume.gdshader")
	mat.set_shader_parameter("trail_strength", trail_opacity)
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var vol := MeshInstance3D.new()
	vol.mesh = box
	vol.material_override = mat
	vol.scale = Vector3.ONE * WORLD_SIZE
	vol.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene_vp.add_child(vol)

	bounds = MeshInstance3D.new()
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in 8:
		for bit in [1, 2, 4]:
			var j: int = i ^ bit
			if j > i:
				im.surface_add_vertex(_corner(i))
				im.surface_add_vertex(_corner(j))
	im.surface_end()
	bounds.mesh = im
	var lm := StandardMaterial3D.new()
	lm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	lm.albedo_color = Color(1, 1, 1, 0.18)
	bounds.material_override = lm
	scene_vp.add_child(bounds)

	scene_vp.audio_listener_enable_3d = true
	audio = CAAudio.new()
	audio.name = "sound"
	audio.unit_size = 20.0
	scene_vp.add_child(audio)

	camera = OrbitCamera.new()
	scene_vp.add_child(camera)
	camera.make_current()


func _on_window_resized() -> void:
	var sz := Vector2i(get_viewport().get_visible_rect().size)
	scene_vp.size = sz
	accum_vp.size = sz
	for c in accum_vp.get_children():
		c.size = sz


func _set_background(c: Color) -> void:
	bg_color = c
	fade_rect.color = c


func _input(event: InputEvent) -> void:
	camera.handle_release(event)


func _corner(i: int) -> Vector3:
	return Vector3((i & 1) - 0.5, ((i >> 1) & 1) - 0.5, ((i >> 2) & 1) - 0.5) * WORLD_SIZE


# ---------------------------------------------------------------- loop

func _process(delta: float) -> void:
	if not sim.is_valid():
		return
	if running:
		_accum += delta * steps_per_second
		var n := mini(int(_accum), max_steps_per_frame)
		_accum -= n
		if _accum > max_steps_per_frame:
			_accum = 0.0
		if n > 0:
			sim.step(n)
			_rate_counter += n
	mat.set_shader_parameter("cells", sim.current_texture())
	if trail_seconds > 0.0:
		# Vanished cells linger as fading cubes for trail_seconds; new cells
		# appear at full strength.
		sim.update_trails(delta / trail_seconds, 1.0,
			mat.get_shader_parameter("show_dying") != false)
		mat.set_shader_parameter("trails", sim.trail_texture())
	mat.set_shader_parameter("trails_on", trail_seconds > 0.0)
	sim.update_occupancy()
	mat.set_shader_parameter("occupancy", sim.occupancy_texture())
	mat.set_shader_parameter("use_occupancy", not _no_occ)
	audio.update_from(sim, steps_per_second, trail_seconds, running)

	_rate_timer += delta
	if _rate_timer >= 0.5:
		_measured_rate = _rate_counter / _rate_timer
		_rate_counter = 0
		_rate_timer = 0.0
	if OS.has_environment("CA_BENCH"):
		_bench()
	var shot := OS.get_environment("CA_SCREENSHOT")
	if shot != "" and Engine.get_process_frames() == int(OS.get_environment("CA_SHOT_FRAME") if OS.has_environment("CA_SHOT_FRAME") else "240"):
		_screenshot(shot)
		get_tree().quit()
	info_label.text = "FPS %d   |   gen %d   |   %.0f gen/s\ngrid %d^3 = %s cells   |   %s" % [
		Engine.get_frames_per_second(), sim.generation, _measured_rate,
		sim.size, _thousands(sim.size * sim.size * sim.size), "running" if running else "paused"]


func _unhandled_input(event: InputEvent) -> void:
	camera.handle_input(event)
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_SPACE: _toggle_pause()
			KEY_R: sim.reseed()
			KEY_N, KEY_RIGHT: sim.step()
			KEY_H, KEY_TAB: ui_root.visible = not ui_root.visible
			KEY_X: _random_rule()
			KEY_P: _screenshot("user://ca_%d.png" % Time.get_unix_time_from_system())
			KEY_F: get_window().mode = Window.MODE_WINDOWED if get_window().mode == Window.MODE_FULLSCREEN else Window.MODE_FULLSCREEN


func _update_trail_params() -> void:
	mat.set_shader_parameter("trail_strength", trail_opacity)
	if trail_seconds <= 0.0:
		sim.clear_trails()


func _toggle_pause() -> void:
	running = not running
	pause_button.text = "Pause" if running else "Play"


func _screenshot(path: String) -> void:
	var img := get_viewport().get_texture().get_image()
	if get_viewport().use_hdr_2d:
		img.convert(Image.FORMAT_RGBA8)   # HDR 2D buffers are linear; encode to sRGB for the PNG
		img.linear_to_srgb()
	img.save_png(path)
	print("Saved screenshot: ", ProjectSettings.globalize_path(path), "  fps=", Engine.get_frames_per_second())


func _set_grid_size(n: int) -> void:
	sim.allocate(n)
	mat.set_shader_parameter("grid_size", n)
	if radius_slider:
		radius_slider.max_value = n / 2
	sim.reseed()


# ---------------------------------------------------------------- rules

func rule_string() -> String:
	return "%s/%s/%d/%s" % [CARules.mask_to_string(sim.survive_mask), CARules.mask_to_string(sim.birth_mask),
		sim.states, "M" if sim.neighborhood == 0 else "VN"]


func _apply_rule_string(r: String) -> bool:
	var p := r.strip_edges().split("/")
	if p.size() != 4 or not p[2].strip_edges().is_valid_int():
		return false
	var s := CARules.parse_set(p[0])
	var b := CARules.parse_set(p[1])
	if s < 0 or b < 0:
		return false
	var nb := p[3].strip_edges().to_upper()
	if nb not in ["M", "VN", "N"]:
		return false
	sim.survive_mask = s
	sim.birth_mask = b
	sim.neighborhood = 0 if nb == "M" else 1
	_set_states(clampi(int(p[2]), 2, 64))
	_sync_rule_ui()
	return true


func _set_states(v: int) -> void:
	sim.states = v
	mat.set_shader_parameter("states", v)


func _sync_rule_ui() -> void:
	survive_edit.text = CARules.mask_to_string(sim.survive_mask)
	birth_edit.text = CARules.mask_to_string(sim.birth_mask)
	states_slider.set_value_no_signal(sim.states)
	_refresh_slider_label(states_slider)
	nb_option.select(sim.neighborhood)
	rule_edit.text = rule_string()
	rule_edit.remove_theme_color_override("font_color")


func _apply_preset(i: int) -> void:
	var p: Dictionary = CARules.PRESETS[i]
	_apply_rule_string(p.rule)
	sim.seed_shape = p.shape
	shape_option.select(p.shape)   # radius and density stay as the sliders set them,
	if sim.density < float(p.get("min_d", 0.0)):   # unless the rule needs denser
		density_slider.value = p.min_d   # its value_changed sets sim.density
		sim.density = p.min_d
	preset_option.select(i)
	sim.reseed()


func _random_rule() -> void:
	var s := 0
	var b := 0
	for k in randi_range(1, 8):
		s |= 1 << randi_range(0, 26)
	for k in randi_range(1, 4):
		b |= 1 << randi_range(1, 12)
	sim.survive_mask = s
	sim.birth_mask = b
	sim.neighborhood = 0 if randf() < 0.85 else 1
	_set_states(randi_range(2, 12))
	_sync_rule_ui()
	sim.reseed()


# ---------------------------------------------------------------- UI

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	ui_root = Control.new()
	ui_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	ui_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(ui_root)

	info_label = Label.new()
	info_label.position = Vector2(530, 12)
	info_label.add_theme_color_override("font_color", Color(0.85, 0.9, 1.0))
	info_label.add_theme_color_override("font_outline_color", Color.BLACK)
	info_label.add_theme_constant_override("outline_size", 4)
	ui_root.add_child(info_label)

	var help := Label.new()
	help.text = "drag: orbit   wheel: zoom   middle: pan   space: pause   N: step   P: screenshot   R: reseed   X: random rule   H: hide UI   F: fullscreen"
	help.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	help.position = Vector2(530, -30)
	help.add_theme_color_override("font_color", Color(1, 1, 1, 0.5))
	help.add_theme_font_size_override("font_size", 11)
	ui_root.add_child(help)

	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.07, 0.1, 0.85)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(10)
	panel.add_theme_stylebox_override("panel", sb)
	panel.position = Vector2(8, 8)
	panel.custom_minimum_size = Vector2(350, 0)
	panel.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	panel.offset_left = 8
	panel.offset_top = 8
	panel.offset_bottom = -8
	panel.offset_right = 505
	ui_root.add_child(panel)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	_vbox = VBoxContainer.new()
	_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vbox.add_theme_constant_override("separation", 5)
	scroll.add_child(_vbox)

	# --- Simulation
	_section("Simulation")
	var row := HBoxContainer.new()
	pause_button = _button("Pause", _toggle_pause, row)
	_button("Step", func(): sim.step(), row)
	_button("Reseed", func(): sim.reseed(), row)
	_button("+Noise", func(): sim.add_noise(), row)
	_vbox.add_child(row)
	_slider("Speed (gen/s)", 1, 240, 1, steps_per_second, func(v): steps_per_second = v)
	_slider("Max gen/frame", 1, 32, 1, max_steps_per_frame, func(v): max_steps_per_frame = int(v))
	size_option = _option("Grid size", GRID_SIZES.map(func(n): return "%d^3" % n),
		func(i): _set_grid_size(GRID_SIZES[i]))
	_check("Wrap edges", sim.wrap, func(v): sim.wrap = v)

	# --- Rule
	_section("Rule  (survive / birth / states / neighbourhood)")
	preset_option = _option("Preset", CARules.PRESETS.map(func(p): return p.name), _apply_preset)
	rule_edit = _line_edit("Rule", "")
	rule_edit.text_submitted.connect(func(t):
		if _apply_rule_string(t):
			sim.reseed()
		else:
			rule_edit.add_theme_color_override("font_color", Color(1, 0.4, 0.4)))
	survive_edit = _line_edit("Survive", "")
	survive_edit.text_changed.connect(func(t):
		var m := CARules.parse_set(t)
		if m >= 0:
			sim.survive_mask = m
			rule_edit.text = rule_string())
	birth_edit = _line_edit("Birth", "")
	birth_edit.text_changed.connect(func(t):
		var m := CARules.parse_set(t)
		if m >= 0:
			sim.birth_mask = m
			rule_edit.text = rule_string())
	states_slider = _slider("States", 2, 40, 1, sim.states, func(v):
		_set_states(int(v))
		rule_edit.text = rule_string())
	nb_option = _option("Neighbourhood", ["Moore (26)", "von Neumann (6)"], func(i):
		sim.neighborhood = i
		rule_edit.text = rule_string())
	var row2 := HBoxContainer.new()
	_button("Random rule", _random_rule, row2)
	_button("Apply + reseed", func():
		if _apply_rule_string(rule_edit.text):
			sim.reseed(), row2)
	_vbox.add_child(row2)

	# --- Seed
	_section("Seed")
	shape_option = _option("Shape", ["Noise cube", "Noise sphere", "Noise full grid", "Single cell"],
		func(i): sim.seed_shape = i)
	radius_slider = _slider("Radius", 1, 48, 1, sim.seed_radius, func(v): sim.seed_radius = v)
	density_slider = _slider("Density", 0.01, 1.0, 0.01, sim.density, func(v): sim.density = v)

	# --- Rendering
	_section("Rendering")
	_option("Colour mode", ["By state (A→B)", "Rainbow distance", "Distance (A→B)", "Position RGB"],
		func(i): mat.set_shader_parameter("color_mode", i)).select(1)
	var crow := HBoxContainer.new()
	_color_button("Colour A", Color(1.0, 0.8, 0.25), "color_a", crow)
	_color_button("Colour B", Color(0.55, 0.05, 0.35), "color_b", crow)
	_vbox.add_child(crow)
	_slider("Palette shift", 0, 1, 0.01, 0, func(v): mat.set_shader_parameter("palette_shift", v))
	_check("Show dying cells", true, func(v): mat.set_shader_parameter("show_dying", v))
	_check("Shadows", true, func(v): mat.set_shader_parameter("shadows", v))
	_slider("Shadow strength", 0, 1, 0.01, 0.6, func(v): mat.set_shader_parameter("shadow_strength", v))
	_slider("Ambient occl.", 0, 1, 0.01, 0.85, func(v): mat.set_shader_parameter("ao_strength", v))
	_slider("Ambient light", 0, 1, 0.01, 0.3, func(v): mat.set_shader_parameter("ambient", v))
	_slider("Edge lines", 0, 1, 0.01, 0.3, func(v): mat.set_shader_parameter("edge_strength", v))
	_slider("3D trails (s)", 0, 5, 0.05, trail_seconds, func(v):
		trail_seconds = v
		_update_trail_params())
	_slider("Trail glow", 0, 1, 0.01, trail_opacity, func(v):
		trail_opacity = v
		_update_trail_params())
	var light_yaw := [0.6]
	var light_pitch := [0.9]
	var upd_light := func():
		var d := Vector3(cos(light_pitch[0]) * sin(light_yaw[0]), sin(light_pitch[0]), cos(light_pitch[0]) * cos(light_yaw[0]))
		mat.set_shader_parameter("light_dir", d)
	upd_light.call()
	_slider("Light yaw", -PI, PI, 0.01, light_yaw[0], func(v):
		light_yaw[0] = v
		upd_light.call())
	_slider("Light pitch", 0.05, 1.55, 0.01, light_pitch[0], func(v):
		light_pitch[0] = v
		upd_light.call())
	_check("Glow", false, func(v): env.glow_enabled = v)
	_check("Bounding box", true, func(v): bounds.visible = v)
	var bg := ColorPickerButton.new()
	bg.color = bg_color
	bg.edit_alpha = true
	bg.custom_minimum_size = Vector2(0, 26)
	bg.focus_mode = Control.FOCUS_NONE
	bg.color_changed.connect(_set_background)
	_labeled("Background", bg)
	var trails := _slider("Persistence", 0, 0.99, 0.01, 0, func(v):
		bg_color.a = 1.0 - v
		bg.color = bg_color
		_set_background(bg_color))
	bg.color_changed.connect(func(c):
		trails.set_value_no_signal(1.0 - c.a)
		_refresh_slider_label(trails))
	var hint := Label.new()
	hint.text = "Background alpha < 1 keeps old frames (trails)"
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.5))
	_vbox.add_child(hint)

	# --- Sound
	_section("Sound")
	_check("Sound on", true, func(v): audio.muted = not v)
	_slider("Volume", 0, 1, 0.01, audio.level, func(v): audio.level = v)

	_section("Camera")
	_check("Auto rotate", true, func(v): camera.auto_rotate = v)
	_slider("Rotate speed", -1, 1, 0.01, camera.auto_speed, func(v): camera.auto_speed = v)


func _section(title: String) -> void:
	var l := Label.new()
	l.text = title
	l.add_theme_color_override("font_color", Color(1.0, 0.78, 0.35))
	_vbox.add_child(HSeparator.new())
	_vbox.add_child(l)


func _labeled(text: String, c: Control) -> void:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = text
	l.custom_minimum_size.x = 115
	row.add_child(l)
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(c)
	_vbox.add_child(row)


func _button(text: String, cb: Callable, parent: Control) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _slider(text: String, mn: float, mx: float, stp: float, val: float, cb: Callable) -> HSlider:
	var s := HSlider.new()
	s.min_value = mn
	s.max_value = mx
	s.step = stp
	s.value = val
	s.focus_mode = Control.FOCUS_NONE
	s.custom_minimum_size.x = 120
	var v := Label.new()
	v.custom_minimum_size.x = 48
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	s.set_meta("label", v)
	_refresh_slider_label(s)
	s.value_changed.connect(func(x):
		_refresh_slider_label(s)
		cb.call(x))
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = text
	l.custom_minimum_size.x = 115
	row.add_child(l)
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(s)
	row.add_child(v)
	_vbox.add_child(row)
	return s


func _refresh_slider_label(s: HSlider) -> void:
	var v: Label = s.get_meta("label")
	v.text = str(int(s.value)) if s.step >= 1.0 else "%.2f" % s.value


func _option(text: String, items: Array, cb: Callable) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	for it in items:
		o.add_item(it)
	o.item_selected.connect(cb)
	_labeled(text, o)
	return o


func _check(text: String, val: bool, cb: Callable) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.button_pressed = val
	c.focus_mode = Control.FOCUS_NONE
	c.toggled.connect(cb)
	_vbox.add_child(c)
	return c


func _line_edit(text: String, val: String) -> LineEdit:
	var e := LineEdit.new()
	e.text = val
	_labeled(text, e)
	return e


func _color_button(text: String, col: Color, param: String, parent: Control) -> void:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	var c := ColorPickerButton.new()
	c.color = col
	c.custom_minimum_size = Vector2(50, 26)
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.focus_mode = Control.FOCUS_NONE
	c.color_changed.connect(func(x): mat.set_shader_parameter(param, x))
	mat.set_shader_parameter(param, col)
	parent.add_child(c)


static func _thousands(n: int) -> String:
	var s := str(n)
	var out := ""
	while s.length() > 3:
		out = "," + s.right(3) + out
		s = s.left(s.length() - 3)
	return s + out


var _bench_gpu := 0.0

## CA_BENCH: uncapped average frame time over frames 300-900, printed, then quits.
func _bench() -> void:
	var vp := get_viewport().get_viewport_rid()
	var f := Engine.get_process_frames()
	if f == 1:
		RenderingServer.viewport_set_measure_render_time(vp, true)
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
	elif f == 300:
		_bench_gpu = Time.get_ticks_usec()
	elif f == 900:
		print("BENCH frame_ms=%.3f gpu_ms=%.3f alive=%d" % [(Time.get_ticks_usec() - _bench_gpu) / 600000.0,
				RenderingServer.viewport_get_measured_render_time_gpu(vp), sim.stats.alive])
		get_tree().quit()

