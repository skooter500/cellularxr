extends Node3D
## XR version of the GPU 3D cellular automaton: passthrough, hand tracking,
## and the sKuareWave UX framework (HoloButton cubes from button.tscn,
## analog.tscn sliders, tip.tscn fingertip areas, hand.gd's pinch gesture,
## xr_camera_3d.gd's recentring).
##
##   - Touch a button with an index fingertip; touch a slider's cube and
##     move your finger up/down to drag it.
##   - Pinch inside the cube to grab it and move/turn it.
##   - Pinch a corner handle and drag to scale the cube (the opposite corner
##     stays put); pinch two corners, one per hand, and pull apart / push
##     together to scale it about their midpoint (and spin it).
##   - Mode button: Off / Draw / Erase. In Draw, an index fingertip inside the
##     cube brings cells to life; in Erase it clears them.
##   - Survive / Birth panels: 27 toggles each = neighbour counts 0..26.

const BUTTON := preload("res://button.tscn")
const ANALOG := preload("res://analog.tscn")
const LABEL := preload("res://label.tscn")
const TIP := preload("res://tip.tscn")
const HAND_SCRIPT := preload("res://hand.gd")
const XR_CAMERA_SCRIPT := preload("res://xr_camera_3d.gd")
const HAND_MAT := preload("res://examples/bge/trans.tres")
const LEFT_HAND := preload("res://addons/hand_pose_detector/hands/LeftHandHumanoid.gltf")
const RIGHT_HAND := preload("res://addons/hand_pose_detector/hands/RightHandHumanoid.gltf")

const GRID_SIZES := [32, 48, 64, 80, 96, 112]
const QUEST_MAX_GRID := 80         # Quest 3 tops out here (the Aura goes to 112)
const PANEL_DISTANCE := 1.65       # rig origin in front of the head (m): the player stands 1.1 m back from the layout's head point
const PANEL_HEIGHT := 0.04         # rig origin height relative to the head (m): the camera script's default (-0.16) + 0.2
const HEAD := Vector3(0, 0.16, 0.55)  # the layout's head point in rig space: panels face it, sliders arc around it
const BTN := 0.045                 # transport button cube size (m)
const BIT := 0.052                 # rule-grid button cube size (m)
const BIT_PITCH := 0.07
const SLIDER_H := 0.42
const SLIDER_ARC_R := 0.6          # sliders stand on an arc this far from the head
const SLIDER_ARC_START := deg_to_rad(38.0)
const SLIDER_ARC_STEP := deg_to_rad(8.5)
const SLIDER_BASE_Y := -0.28
const PRESET_BTN := 0.06
const GRAB_LOST_HOLD := 8.0        # s: a grab survives the hand being out of tracking this long
const GRAB_OPEN_RELEASE := 0.35    # s: a tracked hand must read open this long to let go
const GRAB_RETURN_GRACE := 1.0     # s: after the hand comes back, its pinch has this long to be re-detected
const GRAB_OPEN_MM := 9.0          # mm: fingertips this much wider than their tightest during a grab = letting go
const GRAB_GAP_RECOVER := 15.0     # mm/s: how fast that tightest gap drifts back up (filters misreads)
const GRAB_OPEN_SPEED := 60.0      # mm/s: the gap must be widening this fast to count as letting go
const GRAB_SETTLE_SPEED := 20.0    # mm/s: slower than this the fingers are holding still
const GRAB_TWIST_SPEED := 1.5      # rad/s: a hand turning faster than this isn't letting go (gap readings jump; logged releases turn < 1)
const GRAB_SETTLE_SEC := 0.25      # s: held still this long with the pinch on = still pinching
const WORLD_LOST_HOLD := 3.0       # s: a world drag survives the hand leaving tracking this long
const GRAB_SMOOTH := 8.0
const GRAB_COAST_TAU := 0.35       # s: a dropped-out grab keeps turning this long-ish, slowing
const GRAB_RESUME_SMOOTH := 2.5    # easing rate right after a grab comes back from a dropout (glide, not snap)
const GRAB_RESUME_SEC := 0.6       # s over which it ramps back up to GRAB_SMOOTH
const WORLD_ARM_SEC := 0.15        # s: a free-space pinch must be held this long before it moves anything
const WORLD_DEADZONE_M := 0.02     # m: ...and the hand moved this far
const WORLD_DEADZONE_DEG := 10.0   # deg: ...or turned this much
const WORLD_UI_CLEAR_M := 0.06     # m: pinches closer than this to a button or slider never move the world
const WORLD_COAST_TAU := 0.12     # s: how quickly the layout glides to a stop after a world drag lets go
const WORLD_SMOOTH := 14.0         # world drag easing: higher = tighter to the hand, lower = less jitter           # higher = snappier; the cube eases toward the pinch pose
const MOMENTARY_COOLDOWN_MS := 350
const MAX_STEPS_PER_FRAME := 4
const MIN_SIZE := 0.1
const MAX_SIZE := 1.5
const CORNER_GRAB_R := 0.045        # m: pinch this close to a corner to grab it
const CORNER_HANDLE := 0.022        # m: size of the corner handle cubes
const COLOR_MODES := ["State", "Rainbow", "Distance", "RGB"]

var sim: CAGpu
var mat: ShaderMaterial
var xr_interface: XRInterface
var origin: XROrigin3D
var camera: XRCamera3D
var hands: Array[XRNode3D] = []
var _tips := {}                    # hand -> fingertip Area3D
var rig: Node3D
var vol_root: Node3D
var bounds: MeshInstance3D
var bounds_mat: StandardMaterial3D
var info_label: Label3D
var preset_label: Label3D

var running := true
var steps_per_second := 10.0
var _accum := 0.0
var _rate_counter := 0
var _rate_timer := 0.0
var _measured_rate := 0.0
var preset_index := 0
var grid_index := 2
var color_mode := 1
var auto_spin := true
var spin_speed := 0.2

var trail_seconds := 0.0           # persistence: seconds for the afterimage to fade (0 = off)
var trail_opacity := 0.2
var _preset_buttons: Array[HoloButton] = []
var _survive_buttons: Array[HoloButton] = []
var _birth_buttons: Array[HoloButton] = []
var _sliders := {}                 # title -> analog grab node
var _buttons := {}                 # name -> HoloButton
var _last_press := {}              # HoloButton -> msec

# Pinch grabbing
var _grabbers: Array[XRNode3D] = []
var _was_pinching := {}
var _since_resume := {}            # grabbing hand -> seconds since its pinch came back after a gap
var _grab_gap := {}                # pinching hand -> fingertip-gap state for _letting_go
var _held := {}                    # grabbing hand -> {lost, open, back}: its pinch is missing; the cube is frozen meanwhile
var _world_hands: Array = []       # hands pinching in free space: they drag the whole layout
var _world_seen := {}              # world-drag hand -> seconds in view since it was last lost
var _world_pause := {}             # world-drag hand -> {open, lost}: its pinch is missing, the drag holds
var _world_from := Transform3D()   # rig pose relative to the world-drag anchor when it began
var _world_vel := Vector3.ZERO     # m/s: the layout's motion while dragged (for the glide on release)
var _world_yaw_vel := 0.0          # rad/s: its turn rate likewise
var _world_pivot := Vector3.ZERO   # the world-drag anchor point the glide turns about
var _world_armed := false          # the current world drag got past the stray-pinch guard
var _world_start := Transform3D()  # the anchor when the drag began (for the deadzone)
var _world_hold := 0.0             # s the drag has been held before arming
var _grab_offset := Transform3D()
var _two := {}
var audio: CAAudio
const HAND_MODES := ["Off", "Draw", "Erase"]
const BRUSH_RADIUS_M := 0.01       # fingertip brush radius in the real world
var hand_mode := 0                 # 0 off, 1 draw, 2 erase
var _last_paint := {}              # hand -> last fingertip cell position, for gap-free strokes
var _corner_of := {}               # grabbing hand -> corner index (0..7), or -1 when moving
var _corner_drag := {}             # one-hand corner drag: anchor, start corner, start transform
var _handles: Array[MeshInstance3D] = []
var _handle_mat: StandardMaterial3D
var _handle_hot_mat: StandardMaterial3D
var _target := Transform3D()       # where the pinch wants the cube; vol_root eases toward it
var _has_target := false
var _target_prev := Transform3D()
var _target_frame := -10
var _target_vel := Vector3.ZERO     # m/s: the grab target's motion (for coasting through dropouts)
var _target_ang_vel := Vector3.ZERO # rad/s: its spin likewise
var _help: Node3D                  # the help console, right of the cube; Help fades it in and out
var _help_on := false
var _drag_node: Node3D             # what a free-space pinch drags: the rig, or the help console when pinched on


func _ready() -> void:
	sim = CAGpu.new()
	_setup_environment()
	rig = Node3D.new()
	rig.name = "rig"
	add_child(rig)
	_drag_node = rig
	_setup_xr_rig()
	_build_volume()
	_build_ui()
	_build_help()
	_show_help(true)   # on by default; the Help button hides it
	if not sim.is_valid():
		info_label.text = "Compute shaders unavailable on this renderer"
		return
	_set_grid(grid_index)
	_apply_preset(0)
	_start_xr()


func _exit_tree() -> void:
	mat.set_shader_parameter("cells", null)
	mat.set_shader_parameter("trails", null)
	mat.set_shader_parameter("occupancy", null)
	sim.free_all()


# ---------------------------------------------------------------- XR setup

func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)


func _setup_xr_rig() -> void:
	origin = XROrigin3D.new()
	add_child(origin)
	camera = XRCamera3D.new()
	camera.set_script(XR_CAMERA_SCRIPT)
	camera.near = 0.01
	camera.set("spawn_in_front", rig)
	camera.set("distance_in_front", -PANEL_DISTANCE)
	camera.set("height_offset", PANEL_HEIGHT)
	origin.add_child(camera)
	for side in ["left", "right"]:
		var h := _make_hand(side)
		origin.add_child(h)
		hands.append(h)


func _make_hand(side: String) -> XRNode3D:
	var hand := XRNode3D.new()
	hand.set_script(HAND_SCRIPT)
	hand.name = side
	hand.tracker = "/user/hand_tracker/" + side
	hand.show_when_tracked = true
	hand.visible = false  # shown by XRNode3D once the hand is tracked
	var g: Label3D = LABEL.instantiate()
	g.name = "gesture"
	g.visible = false
	hand.add_child(g)
	var model: Node3D = (LEFT_HAND if side == "left" else RIGHT_HAND).instantiate()
	hand.add_child(model)
	var skel: Skeleton3D = model.find_children("*", "Skeleton3D", true, false)[0]
	var mod := XRHandModifier3D.new()
	mod.hand_tracker = hand.tracker
	skel.add_child(mod)
	for mi: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		mi.set_surface_override_material(0, HAND_MAT)
	# tip.tscn is saved on bone 24 (the little finger); setting only bone_name
	# outside the tree doesn't re-resolve the index, so set both.
	var tip: BoneAttachment3D = TIP.instantiate()
	skel.add_child(tip)
	var bone := ("Left" if side == "left" else "Right") + "IndexTip"
	tip.bone_name = bone
	tip.bone_idx = skel.find_bone(bone)
	_tips[hand] = tip.get_child(0)
	return hand


func _start_xr() -> void:
	xr_interface = XRServer.find_interface("OpenXR")
	if not (xr_interface and xr_interface.is_initialized()):
		print("OpenXR not running - desktop preview")
		return
	print("OpenXR initialised")
	var vp := get_viewport()
	vp.use_xr = true
	vp.transparent_bg = true
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	# No foveation / variable-rate shading: it pixelated the voxels.
	vp.vrs_mode = Viewport.VRS_DISABLED
	xr_interface.session_begun.connect(_on_session_begun)
	xr_interface.pose_recentered.connect(func() -> void: camera.center())
	_enable_passthrough()


func _enable_passthrough() -> void:
	var modes: Array = xr_interface.get_supported_environment_blend_modes()
	if XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND in modes:
		xr_interface.environment_blend_mode = XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND
		print("Passthrough: alpha blend")
	elif xr_interface.is_passthrough_supported():
		print("Passthrough: start_passthrough ", xr_interface.start_passthrough())
	else:
		print("Passthrough not supported")


func _on_session_begun() -> void:
	var rate: float = xr_interface.get_display_refresh_rate()
	for r in xr_interface.get_available_display_refresh_rates():
		if r > rate and r <= 90.0:
			rate = r
	if rate > 0.0:
		xr_interface.set_display_refresh_rate(rate)
		Engine.physics_ticks_per_second = int(rate)


# ---------------------------------------------------------------- volume

func _build_volume() -> void:
	vol_root = Node3D.new()
	vol_root.name = "volume"
	vol_root.position = Vector3(0, 0.14, -0.6)
	vol_root.scale = Vector3.ONE * 0.4
	rig.add_child(vol_root)

	mat = ShaderMaterial.new()
	mat.shader = load("res://shaders/volume.gdshader")
	mat.set_shader_parameter("trail_strength", trail_opacity)
	mat.set_shader_parameter("shadows", false)
	mat.set_shader_parameter("color_mode", color_mode)
	mat.set_shader_parameter("light_dir", Vector3(0.4, 0.8, 0.45))
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var vol := MeshInstance3D.new()
	vol.mesh = box
	vol.material_override = mat
	vol.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	vol_root.add_child(vol)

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
	bounds_mat = StandardMaterial3D.new()
	bounds_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bounds_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bounds_mat.albedo_color = Color(1, 1, 1, 0.25)
	bounds.material_override = bounds_mat
	vol_root.add_child(bounds)

	audio = CAAudio.new()
	audio.name = "sound"
	audio.unit_size = 1.5
	audio.max_db = 6.0
	vol_root.add_child(audio)

	# Corner handles: pinch one to drag-scale the cube.
	_handle_mat = StandardMaterial3D.new()
	_handle_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_handle_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_handle_mat.albedo_color = Color(1, 1, 1, 0.35)
	_handle_hot_mat = _handle_mat.duplicate()
	_handle_hot_mat.albedo_color = Color(0.4, 1.0, 1.0, 0.95)
	var hbox := BoxMesh.new()
	hbox.size = Vector3.ONE * CORNER_HANDLE
	for i in 8:
		var hm := MeshInstance3D.new()
		hm.name = "corner_%d" % i
		hm.mesh = hbox
		hm.material_override = _handle_mat
		hm.position = _corner(i)
		hm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		vol_root.add_child(hm)
		_handles.append(hm)


func _corner(i: int) -> Vector3:
	return Vector3((i & 1) - 0.5, ((i >> 1) & 1) - 0.5, ((i >> 2) & 1) - 0.5)


# ---------------------------------------------------------------- UI

func _panel(panel_name: String, pos: Vector3, tilt := false) -> Node3D:
	var p := Node3D.new()
	p.name = panel_name
	p.position = pos
	if tilt:
		p.basis = Basis.looking_at(pos - HEAD, Vector3.UP)  # +Z points at the head
	else:
		p.rotation.y = atan2(HEAD.x - pos.x, HEAD.z - pos.z)  # +Z faces the head
	rig.add_child(p)
	return p


func _label(parent: Node3D, text: String, pos: Vector3, font_size := 28) -> Label3D:
	var l: Label3D = LABEL.instantiate()
	l.text = text
	l.font_size = font_size
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.position = pos
	parent.add_child(l)
	return l


func _button(parent: Node3D, bname: String, text: String, pos: Vector3, hue: float,
		toggle: bool, cb: Callable, size := BTN, text_on_face := false, vivid := false) -> HoloButton:
	var b: HoloButton = BUTTON.instantiate()
	b.name = bname
	b.use_random_colors = false
	if vivid:   # fully saturated and more opaque, both off and on
		b.out_color = Color.from_hsv(hue, 1.0, 1.0, 0.5)
		b.in_color = Color.from_hsv(hue, 0.8, 1.0, 1.0)
	else:
		b.out_color = Color.from_hsv(hue, 0.85, 1.0, 0.12 if text_on_face else 0.3)
		b.in_color = Color.from_hsv(hue, 0.55, 1.0, 0.85)
	b.btype = HoloButton.BType.TOGGLE if toggle else HoloButton.BType.IN_OUT
	b.position = pos
	b.scale = Vector3.ONE * (size / 0.06)
	parent.add_child(b)
	var l: Label3D
	if text_on_face:
		l = _label(parent, text, pos + Vector3(0, 0, size * 0.5 + 0.002), int(clampf(size * 1400.0, 30.0, 80.0)))
	else:
		l = _label(parent, text, pos + Vector3(0, size * 0.5 + 0.014, 0), 30)
	b.set_meta("label", l)
	b.area_entered.connect(func(area: Area3D) -> void: _on_button(b, area, toggle, cb))
	_buttons[bname] = b
	return b


func _on_button(b: HoloButton, area: Area3D, toggle: bool, cb: Callable) -> void:
	if not area.is_in_group("finger_tip"):
		return
	if not toggle:
		var now := Time.get_ticks_msec()
		if now - int(_last_press.get(b, -100000)) < MOMENTARY_COOLDOWN_MS:
			return
		_last_press[b] = now
	cb.call(b)


func _is_on(b: HoloButton) -> bool:
	return b.state == HoloButton.State.ON


func _set_toggle(b: HoloButton, on: bool) -> void:
	if on:
		b.turn_on()
	else:
		b.turn_off()


func _slider(parent: Node3D, title: String, pos: Vector3, mn: float, mx: float, val: float,
		whole: bool, hue: float, cb: Callable) -> Node:
	var a: Node3D = ANALOG.instantiate()
	a.name = title
	a.position = pos
	var grab = a.get_node("grab")
	grab.use_random_colors = false
	grab.out_color = Color.from_hsv(hue, 0.85, 1.0, 0.45)
	grab.in_color = Color.from_hsv(hue, 0.55, 1.0, 0.85)
	grab.min = mn
	grab.max = mx
	grab.value = val
	grab.whole = whole
	grab.height = SLIDER_H
	parent.add_child(a)
	var t: Label3D = a.get_node("title")
	t.text = title
	t.font_size = 36
	grab.value_changed.connect(cb)
	_sliders[title] = grab
	return grab


func _build_ui() -> void:
	info_label = _label(rig, "", vol_root.position + Vector3(0, 0.27, 0), 44)

	# --- Centre: transport + render toggles
	var c := _panel("centre", Vector3(0, -0.12, 0.02))
	preset_label = _label(c, "", Vector3(0, 0.08, 0), 48)
	var row_a := [
		["play", "Play", 0.33, true, func(b): _set_running(_is_on(b))],
		["step", "Step", 0.55, false, func(_b): sim.step()],
		["reseed", "Reseed", 0.08, false, func(_b): sim.reseed()],
		["noise", "+Noise", 0.15, false, func(_b): sim.add_noise()],
		["random", "Random", 0.8, false, func(_b): _random_rule()],
		["prev", "Prev", 0.6, false, func(_b): _apply_preset(posmod(preset_index - 1, CARules.PRESETS.size()))],
		["next", "Next", 0.6, false, func(_b): _apply_preset(posmod(preset_index + 1, CARules.PRESETS.size()))],
		["sound", "Sound", 0.2, true, func(b): audio.muted = not _is_on(b)],
		["help", "Help", 0.95, true, func(b): _show_help(_is_on(b))],
	]
	_row(c, row_a, 0.0)
	var row_b := [
		["nbhd", "Moore", 0.45, true, func(b): _set_neighbourhood(1 if _is_on(b) else 0)],
		["wrap", "Wrap", 0.5, true, func(b): sim.wrap = _is_on(b)],
		["colour", "Rainbow", 0.9, false, func(b): _cycle_colour(b)],
		["shadows", "Shadow", 0.7, true, func(b): mat.set_shader_parameter("shadows", _is_on(b))],
		["dying", "Dying", 0.0, true, func(b): mat.set_shader_parameter("show_dying", _is_on(b))],
		["grid", "64^3", 0.25, false, func(b): _cycle_grid(b)],
		["spin", "Spin", 0.38, true, func(b): auto_spin = _is_on(b)],
		["recenter", "Center", 0.12, false, func(_b): camera.center()],
		["handmode", "Off", 0.02, false, func(b): _cycle_hand_mode(b)],
	]
	_row(c, row_b, -0.085)
	_set_toggle(_buttons["play"], true)
	_set_toggle(_buttons["wrap"], true)
	_set_toggle(_buttons["dying"], true)
	_set_toggle(_buttons["spin"], true)
	_set_toggle(_buttons["sound"], true)
	_set_toggle(_buttons["help"], true)

	# --- Below the transport: rule editor (survive / birth neighbour counts)
	# on a tilted desk, shifted down so its top row clears the transport.
	var l := _panel("rules", Vector3(0, -0.46, 0.22), true)
	var ry := -0.1
	_label(l, "Survive", Vector3(0, 0.36 + ry, 0), 64)
	_label(l, "Birth", Vector3(0, 0.07 + ry, 0), 64)
	for n in 27:
		var col := n % 9
		var row := n / 9
		var x := (col - 4) * BIT_PITCH
		var nn := n
		_survive_buttons.append(_button(l, "survive_%d" % n, str(n), Vector3(x, 0.30 + ry - row * BIT_PITCH, 0),
			0.32, true, func(b): _on_bit(true, nn, _is_on(b)), BIT, true))
		_birth_buttons.append(_button(l, "birth_%d" % n, str(n), Vector3(x, 0.01 + ry - row * BIT_PITCH, 0),
			0.58, true, func(b): _on_bit(false, nn, _is_on(b)), BIT, true))

	# --- Right: sliders
	_slider(_arc_slot(0), "Speed", Vector3.ZERO, 1, 60, steps_per_second, true, 0.33,
		func(v): steps_per_second = v)
	_slider(_arc_slot(1), "States", Vector3.ZERO, 2, 20, 5, true, 0.0,
		func(v): _set_states(int(v)))
	_slider(_arc_slot(2), "Radius", Vector3.ZERO, 1, 32, 6, true, 0.08,
		func(v): sim.seed_radius = v)
	_slider(_arc_slot(3), "Density", Vector3.ZERO, 0.05, 1.0, 0.4, false, 0.15,
		func(v): sim.density = v)
	_slider(_arc_slot(4), "Palette", Vector3.ZERO, 0.0, 1.0, 0.0, false, 0.9,
		func(v): mat.set_shader_parameter("palette_shift", v))
	_slider(_arc_slot(5), "Edges", Vector3.ZERO, 0.0, 1.0, 0.3, false, 0.7,
		func(v): mat.set_shader_parameter("edge_strength", v))
	_slider(_arc_slot(6), "Spin", Vector3.ZERO, -1.0, 1.0, spin_speed, false, 0.38,
		func(v): spin_speed = v)
	_slider(_arc_slot(7), "Persist", Vector3.ZERO, 0.0, 5.0, trail_seconds, false, 0.48,
		func(v):
			trail_seconds = v
			_update_trail_params())
	_slider(_arc_slot(8), "Glow", Vector3.ZERO, 0.0, 1.0, trail_opacity, false, 0.85,
		func(v):
			trail_opacity = v
			_update_trail_params())

	_slider(_arc_slot(9), "Volume", Vector3.ZERO, 0.0, 1.0, audio.level, false, 0.2,
		func(v): audio.level = v)

	# --- Left: presets
	var pp := _panel("presets", Vector3(-0.6, -0.22, 0.3))
	var cols := 3
	for i in CARules.PRESETS.size():
		var idx := i
		var x := (i % cols - 1) * 0.25 - 0.08
		var y := 0.34 - (i / cols) * 0.08
		var b := _button(pp, "preset_%d" % i, "", Vector3(x, y, 0), float(i) / CARules.PRESETS.size(),
			true, func(_b): _apply_preset(idx), PRESET_BTN, true, true)
		var pl := _label(pp, CARules.PRESETS[i].name, Vector3(x + PRESET_BTN * 0.5 + 0.012, y, 0), 40)
		pl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		_preset_buttons.append(b)


# ---------------------------------------------------------------- help console

# Short lines, "---------" between sections, like skuarewave's console.
# ASCII art: "#" live, "~" empty. The console font isn't monospaced, but
# those two are the same width in it ("." is much narrower), so grids line up.
# One entry per line (join, not backslash continuation).
const HELP_LINES := [
	"Cellular XR",
	"---------",
	"Tap buttons with fingertip",
	"Presets are on the left",
	"Survive and Birth on the desk",
	"Sliders on the right",
	"---------",
	"Pinch empty space to move everything",
	"Or walk",
	"Pinch this text to move it",	
	"Pinch inside the cube to move it",
	"Pinch a corner to resize",
	"Draw adds cells, Erase will remove them",
	"Rules have sounds",
	"---------",
	"Created by @skooter500",
	"---------",
	"Based on the Game of Life",
	"by John Horton Conway (1937-2020)",
	"Scientific American, October 1970",
	"---------",
	"THE RULES OF LIFE",
	"Cells have 8 neighbours.",
	"Each generation:",
	"Loneliness: a live cell with",
	"  fewer than 2 live neighbours dies",
	"Overpopulation: a live cell with",
	"  more than 3 live neighbours dies",
	"Survival: with 2 or 3 it lives on",
	"Birth: an empty cell with exactly",
	"  3 live neighbours comes alive",
	"---------",
	"IN CODE",
	"n = live_neighbours(cell)",
	"if alive:",
	"    alive = n == 2 or n == 3",
	"else:",
	"    alive = n == 3",
	"---------",
	"BLOCK: never changes",
	"  ~~~~",
	"  ~##~",
	"  ~##~",
	"  ~~~~",
	"---------",
	"BLINKER: flips every step",
	"  now        next",
	"  ~~~~~     ~~~~~",
	"  ~~#~~     ~~~~~",
	"  ~~#~~     ~###~",
	"  ~~#~~     ~~~~~",
	"  ~~~~~     ~~~~~",
	"---------",
	"GLIDER: walks across the grid",
	"  now        next",
	"  ~#~~~     ~~~~~",
	"  ~~#~~     #~#~~",
	"  ###~~     ~##~~",
	"  ~~~~~     ~#~~~",
	"---------",
	"Mathematics is the simple bit.",
	"It's the stuff we can understand.",
	"It's cats that are complicated.",
	"I mean, what is it in those little",
	"molecules and stuff that make one cat",
	"behave differently to another,",
	"or that make a cat?",
	"  - John Horton Conway, 2004",
	"---------",
	"There is grandeur in this view of life,",
	"with its several powers, having been",
	"originally breathed into a few forms",
	"or into one; and that, whilst this",
	"planet has gone cycling on according",
	"to the fixed law of gravity, from so",
	"simple a beginning endless forms most",
	"beautiful and most wonderful have been,",
	"and are being, evolved.",
	"  - Charles Darwin",
	"  On the Origin of Species, 1859",
	"---------",
	"CELLULAR XR IN THREE DIMENSIONS!",
	"Cells have 26 neighbours",
	"You set the rules.",
	"A rule reads",
	"  survive / birth / states / N",
	"Clouds 1 is",
	"  13-26 / 13-14,17-19 / 2 / M",
	"  live cells survive with 13-26,",
	"  empty cells are born with",
	"  13-14 or 17-19 live neighbours",
	"States: above 2, dying cells fade",
	"  through states before vanishing",
	"N: M counts all 26 (Moore),",
	"  VN only the 6 faces (von Neumann)",
	"---------",
	"Preset rules from Softology's",
	"3D cellular automata collection",
	"---------",
	"Made with Godot Engine",
	"(c) Juan Linietsky, Ariel Manzur",
	"and Godot Engine contributors.",
	"MIT license",
	"godotengine.org/license",
	"---------",
	"Thanks to the Godot XR team,",
	"Godó Gaedhleach",
	"---------",
]
const HELP_LINES_SHOWN := 22       # the console scrolls: only the newest lines show
const HELP_LOOP_PAUSE := 6.0       # s on the last page before it types from the top again
const CONSOLE_FONT := preload("res://fonts/Minecraft.ttf")   # skuarewave's console font
const HELP_FONT_SIZE := 44
const HELP_WIDTH := 0.8            # m: the console's line width
const HELP_HEIGHT := 0.56          # m: how tall HELP_LINES_SHOWN lines run (for pinching it)
const HELP_POS := Vector3(0.75, 0.3, -0.6)   # top centre of the console, right of the cube
const FADE_SEC := 0.6
var _help_tw: Typewriter
var _help_fade: Tween


## The help console: skuarewave's console look (its pixel font, top-left
## aligned, typed out a character at a time), standing right of the cube
## and facing the head. Hidden until Help; a pinch on it moves it.
func _build_help() -> void:
	_help = _panel("help", HELP_POS)
	var t := _label(_help, "", Vector3.ZERO, HELP_FONT_SIZE)
	t.font = CONSOLE_FONT
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	t.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	t.width = HELP_WIDTH / t.pixel_size
	_help_tw = Typewriter.new()
	_help_tw.label = t
	_help_tw.max_lines = HELP_LINES_SHOWN
	_help_tw.finished.connect(func() -> void:
		await get_tree().create_timer(HELP_LOOP_PAUSE).timeout
		if _help_on and _help_tw.is_done():
			_help_tw.type("\n".join(HELP_LINES)))
	_help.add_child(_help_tw)
	_help.visible = false


func _show_help(on: bool) -> void:
	_help_on = on
	if _help_fade and _help_fade.is_valid():
		_help_fade.kill()
	if on:
		_help_tw.type("\n".join(HELP_LINES))
	_help_fade = _fade(_help, on)


## True if world point p is within WORLD_UI_CLEAR_M of a button or slider
## (a hand tapping controls often closes enough to read as a pinch).
func _near_controls(p: Vector3) -> bool:
	for b in _buttons.values():
		var n := b as Node3D
		if n and n.is_visible_in_tree() and n.global_position.distance_to(p) < WORLD_UI_CLEAR_M:
			return true
	for g in _sliders.values():
		var n := g as Node3D
		if n and n.is_visible_in_tree() and n.global_position.distance_to(p) < WORLD_UI_CLEAR_M:
			return true
	return false


## True if world point p is on the help console (when it is showing).
func _on_help(p: Vector3) -> bool:
	if not _help_on:
		return false
	var l := _help.global_transform.affine_inverse() * p
	var m := 0.05
	return absf(l.x) <= HELP_WIDTH * 0.5 + m and l.y <= m and l.y >= -HELP_HEIGHT - m and absf(l.z) <= 0.1


## Fades a node and everything under it in (show) or out over secs, by the
## geometry's own transparency, so it works the same for any of them.
## Fading out hides the node at the end.
func _fade(node: Node3D, show: bool, secs := FADE_SEC) -> Tween:
	var geos: Array = node.find_children("*", "GeometryInstance3D", true, false)
	if node is GeometryInstance3D:
		geos.append(node)
	var tw := create_tween().set_parallel(true)
	if show:
		if not node.visible:
			for g in geos:
				g.transparency = 1.0
		node.visible = true
		for g in geos:
			tw.tween_property(g, "transparency", 0.0, secs)
	else:
		for g in geos:
			tw.tween_property(g, "transparency", 1.0, secs)
		tw.chain().tween_callback(func() -> void: node.visible = false)
	return tw


## A node on the right-hand arc around the head, turned to face it, for slider i.
func _arc_slot(i: int) -> Node3D:
	var a := SLIDER_ARC_START + i * SLIDER_ARC_STEP
	var pos := HEAD + Vector3(sin(a) * SLIDER_ARC_R, 0.0, -cos(a) * SLIDER_ARC_R)
	pos.y = SLIDER_BASE_Y
	return _panel("slider_%d" % i, pos)


func _row(parent: Node3D, items: Array, y: float) -> void:
	var pitch := 0.08
	var x0 := -pitch * (items.size() - 1) * 0.5
	for i in items.size():
		var it: Array = items[i]
		_button(parent, it[0], it[1], Vector3(x0 + i * pitch, y, 0), it[2], it[3], it[4])


# ---------------------------------------------------------------- actions

func _update_trail_params() -> void:
	mat.set_shader_parameter("trail_strength", trail_opacity)
	if trail_seconds <= 0.0:
		sim.clear_trails()


func _set_running(on: bool) -> void:
	running = on


func _set_neighbourhood(nb: int) -> void:
	sim.neighborhood = nb
	_buttons["nbhd"].get_meta("label").text = "Moore" if nb == 0 else "VonN"
	_set_toggle(_buttons["nbhd"], nb == 1)
	_update_rule_label(true)


func _set_states(v: int) -> void:
	sim.states = v
	mat.set_shader_parameter("states", v)
	_update_rule_label(true)


func _cycle_colour(b: HoloButton) -> void:
	color_mode = (color_mode + 1) % COLOR_MODES.size()
	mat.set_shader_parameter("color_mode", color_mode)
	b.get_meta("label").text = COLOR_MODES[color_mode]


func _cycle_hand_mode(b: HoloButton) -> void:
	hand_mode = (hand_mode + 1) % HAND_MODES.size()
	b.get_meta("label").text = HAND_MODES[hand_mode]
	_last_paint.clear()
	_update_bounds_colour()


## Cube outline: cyan while grabbed, green in Draw, red in Erase, else faint white.
func _update_bounds_colour() -> void:
	if not _grabbers.is_empty():
		bounds_mat.albedo_color = Color(0.4, 1.0, 1.0, 0.8)
	elif hand_mode == 1:
		bounds_mat.albedo_color = Color(0.3, 1.0, 0.4, 0.7)
	elif hand_mode == 2:
		bounds_mat.albedo_color = Color(1.0, 0.3, 0.3, 0.7)
	else:
		bounds_mat.albedo_color = Color(1, 1, 1, 0.25)


## Draw / Erase: each index fingertip inside the cube paints a capsule from
## where it was last frame to where it is now. Pinching hands don't paint.
func _update_paint() -> void:
	if hand_mode == 0:
		return
	var n := float(sim.size)
	var inv := vol_root.global_transform.affine_inverse()
	var r := maxf(0.8, BRUSH_RADIUS_M / (vol_root.scale.x / n))
	for h in hands:
		var ok: bool = h.visible and h not in _grabbers and h.get("gesture") != "Index Pinch"
		var local := inv * (_tips[h] as Node3D).global_position   # paint with the index tip
		if ok and absf(local.x) <= 0.5 and absf(local.y) <= 0.5 and absf(local.z) <= 0.5:
			var c := (local + Vector3.ONE * 0.5) * n
			var prev: Vector3 = _last_paint.get(h, c)
			sim.paint(prev, c, r, 1.0 if hand_mode == 1 else 0.0)
			_last_paint[h] = c
		else:
			_last_paint.erase(h)


func _cycle_grid(b: HoloButton) -> void:
	_set_grid((grid_index + 1) % _grid_count())
	sim.reseed()
	b.get_meta("label").text = "%d^3" % GRID_SIZES[grid_index]


## How many of GRID_SIZES this headset offers: Quest 3 stops at QUEST_MAX_GRID.
func _grid_count() -> int:
	if OS.get_model_name().to_lower().contains("quest"):
		return GRID_SIZES.find(QUEST_MAX_GRID) + 1
	return GRID_SIZES.size()


func _set_grid(i: int) -> void:
	grid_index = i
	sim.allocate(GRID_SIZES[i])
	mat.set_shader_parameter("grid_size", GRID_SIZES[i])


func _on_bit(survive: bool, n: int, on: bool) -> void:
	if survive:
		sim.survive_mask = (sim.survive_mask | (1 << n)) if on else (sim.survive_mask & ~(1 << n))
	else:
		sim.birth_mask = (sim.birth_mask | (1 << n)) if on else (sim.birth_mask & ~(1 << n))
	_update_rule_label(true)


func _apply_preset(i: int) -> void:
	preset_index = i
	var p: Dictionary = CARules.PRESETS[i]
	var r := CARules.parse_rule(p.rule)
	sim.survive_mask = r.survive
	sim.birth_mask = r.birth
	sim.seed_shape = p.shape   # radius and density stay as the sliders set them,
	if sim.density < float(p.get("min_d", 0.0)):   # unless the rule needs denser
		sim.density = p.min_d
		_sliders["Density"].set_value(p.min_d)
	_sliders["States"].set_value(r.states)
	_set_states(r.states)
	_set_neighbourhood(r.neighborhood)
	_sync_bits()
	for k in _preset_buttons.size():
		_set_toggle(_preset_buttons[k], k == i)
	_update_rule_label(false)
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
	var states := randi_range(2, 12)
	_sliders["States"].set_value(states)
	_set_states(states)
	_set_neighbourhood(0 if randf() < 0.85 else 1)
	_sync_bits()
	_update_rule_label(true)
	sim.reseed()


func _sync_bits() -> void:
	for n in 27:
		_set_toggle(_survive_buttons[n], (sim.survive_mask >> n) & 1 == 1)
		_set_toggle(_birth_buttons[n], (sim.birth_mask >> n) & 1 == 1)


func _update_rule_label(custom: bool) -> void:
	if preset_label == null:
		return
	var rule := CARules.rule_string(sim.survive_mask, sim.birth_mask, sim.states, sim.neighborhood)
	var pname: String = CARules.PRESETS[preset_index].name
	if custom and rule != CARules.PRESETS[preset_index].rule.replace(" ", ""):
		pname = "Custom"
	preset_label.text = "%s    %s" % [pname, rule]


# ---------------------------------------------------------------- loop

func _process(delta: float) -> void:
	if not sim.is_valid():
		return
	if running:
		_accum += delta * steps_per_second
		var n := mini(int(_accum), MAX_STEPS_PER_FRAME)
		_accum -= n
		if _accum > MAX_STEPS_PER_FRAME:
			_accum = 0.0
		if n > 0:
			sim.step(n)
			_rate_counter += n
	_update_paint()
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
	mat.set_shader_parameter("use_occupancy", true)

	audio.update_from(sim, steps_per_second, trail_seconds, running)
	_update_grab(delta)
	_update_world_drag(delta)
	_update_handles()
	if auto_spin and not _has_target:
		vol_root.rotate_object_local(Vector3.UP, spin_speed * delta)

	_rate_timer += delta
	if _rate_timer >= 0.5:
		_measured_rate = _rate_counter / _rate_timer
		_rate_counter = 0
		_rate_timer = 0.0
		info_label.text = "gen %d   %.0f gen/s   %d fps   %d^3" % [
			sim.generation, _measured_rate, Engine.get_frames_per_second(), sim.size]


# ---------------------------------------------------------------- pinch grab

func _pinch_point(h: XRNode3D) -> Vector3:
	var tip := (_tips[h] as Node3D).global_position
	return h.pinch_midpoint(tip) if h.has_method("pinch_midpoint") else tip


func _hand_pose(h: XRNode3D) -> Transform3D:
	return Transform3D(h.global_basis.orthonormalized(), _pinch_point(h))


func _inside_volume(p: Vector3) -> bool:
	var local := vol_root.global_transform.affine_inverse() * p
	var margin := 0.05 / vol_root.scale.x
	return absf(local.x) <= 0.5 + margin and absf(local.y) <= 0.5 + margin and absf(local.z) <= 0.5 + margin


## Index of the cube corner within CORNER_GRAB_R of world point p, else -1.
func _nearest_corner(p: Vector3) -> int:
	var best := -1
	var best_d := CORNER_GRAB_R
	for i in 8:
		var d := (vol_root.global_transform * _corner(i)).distance_to(p)
		if d < best_d:
			best_d = d
			best = i
	return best


## Keeps the corner handles a fixed real-world size and lights the ones a
## fingertip is near or holding.
func _update_handles() -> void:
	var hot := {}
	for h in hands:
		if h.visible:
			var c := _nearest_corner(_pinch_point(h))
			if c >= 0:
				hot[c] = true
	for h in _grabbers:
		if int(_corner_of.get(h, -1)) >= 0:
			hot[int(_corner_of[h])] = true
	var inv := 1.0 / maxf(vol_root.scale.x, 0.001)
	for i in 8:
		_handles[i].scale = Vector3.ONE * inv
		_handles[i].material_override = _handle_hot_mat if hot.has(i) else _handle_mat


## Where the cube is heading: the eased-toward target while one exists.
func _grab_base() -> Transform3D:
	return _target if _has_target else vol_root.global_transform


func _update_grab(delta: float) -> void:
	var changed := false
	var freeze := false   # a grabbing hand's fingers are opening: hold the cube still
	for h in hands:
		var tracked: bool = h.visible and (not h.has_method("is_tracked") or h.is_tracked())
		var pinching: bool = tracked and h.get("gesture") == "Index Pinch"
		if h in _grabbers:
			# Fingers snapping open: freeze the cube at once. Let go as soon as
			# the pinch itself is off (no extra wait), so the other hand can
			# take over; if the fingers turn out to be still pinched (a fast
			# turn of the hand makes the tips read jumpy), carry on. Not just
			# after the hand came back into view: its joints read junk then.
			var settling: bool = (_held.has(h) and float(_held[h].lost) > 0.0) \
				or float(_since_resume.get(h, INF)) < GRAB_RETURN_GRACE * 1.5
			var lg: bool = tracked and _letting_go(h, delta) and not settling
			if lg and not pinching:
				print("grab %s: released (fingers opened)" % h.name)
				_release_cube(h)
				changed = true
				continue
			if lg:
				freeze = true
				continue
			if not pinching:
				# The pinch dropped out: the hand left tracking (e.g. out of the
				# cameras' view) or the gesture flickered. Hold the cube still
				# instead of dropping it, and carry on if the pinch comes back.
				if not _held.has(h):
					print("grab %s: pinch missing (tracked=%s) - holding  %s" % [h.name, tracked,
						h.call("track_report") if h.has_method("track_report") else ""])
				elif Engine.get_process_frames() % 18 == 0 and h.has_method("track_report"):
					print("grab %s:   still missing  %s" % [h.name, h.track_report()])
				var st: Dictionary = _held.get(h, {"lost": 0.0, "open": 0.0, "back": INF})
				_held[h] = st
				var release := false
				if not tracked:
					st.lost += delta
					st.open = 0.0
					st.back = 0.0  # will count up once the hand is seen again
					release = st.lost > GRAB_LOST_HOLD
				else:
					st.back += delta
					st.open += delta
					# Just back in view: the joints read junk for a moment and the
					# pinch needs a few frames to register, so wait longer.
					var fresh: bool = (st.lost > 0.0 and st.back < GRAB_RETURN_GRACE) \
						or float(_since_resume.get(h, INF)) < GRAB_RETURN_GRACE * 1.5
					var limit := GRAB_RETURN_GRACE if fresh else GRAB_OPEN_RELEASE
					release = st.open > limit
				if not release:
					continue
				print("grab %s: released (lost %.2f s, open %.2f s, tracked=%s)" % [h.name, st.lost, st.open, tracked])
				if tracked:
					_has_target = false   # let go: stop where it is, no glide
				_release_cube(h)
				_was_pinching[h] = false
				changed = true
			elif _held.has(h):
				print("grab %s: pinch back after %.2f s lost - resumed" % [h.name, float(_held[h].lost)])
				if float(_held[h].lost) > 0.0:
					_since_resume[h] = 0.0
				_held.erase(h)
				# Keep the original hold (no re-anchor): the cube glides back to
				# where the hand now carries it, as if it was never let go.
			else:
				_since_resume[h] = float(_since_resume.get(h, INF)) + delta
			continue
		var was: bool = _was_pinching.get(h, false)
		_was_pinching[h] = pinching
		if pinching and not was:
			# A new pinch takes over from a hand that is letting go.
			if _drop_stale_holds():
				changed = true
			var c := _nearest_corner(_pinch_point(h))
			if c >= 0 or _inside_volume(_pinch_point(h)):
				if h in _world_hands:
					_world_hands.erase(h)
					_world_pause.erase(h)
					_begin_world_drag()
				_grabbers.append(h)
				_grab_gap.erase(h)
				_corner_of[h] = c
				_was_pinching[h] = true
				changed = true
			elif _grabbers.is_empty() and h not in _world_hands and not _near_controls(_pinch_point(h)):
				if _world_hands.is_empty():
					# A pinch on the help console moves just the console;
					# anywhere else moves everything.
					_drag_node = _help if _on_help(_pinch_point(h)) else rig
					_world_vel = Vector3.ZERO
					_world_yaw_vel = 0.0
				_world_hands.append(h)
				_grab_gap.erase(h)
				_begin_world_drag()
	if changed:
		_begin_grab()
	if freeze:
		_has_target = false
		return
	if not _held.is_empty():
		# A grabbing hand's pinch is missing. Out of view: keep easing to the
		# last target. In view but open: it is letting go, so stop dead.
		var opening := false
		for h in _held:
			opening = opening or float(_held[h].open) > 0.0
		if opening:
			_has_target = false
		elif _has_target:
			_coast_target(delta)   # out of view: carry on the way it was going, slowing
			_ease_toward_target(delta)
		return
	if _grabbers.size() == 1 and int(_corner_of[_grabbers[0]]) >= 0:
		# Corner drag: uniform scale about the opposite corner, so the grabbed
		# corner follows the pinch along the cube's diagonal.
		var d0: Vector3 = _corner_drag.corner - _corner_drag.anchor
		var p: Vector3 = _pinch_point(_grabbers[0]) + _corner_drag.offset
		var start_scale: float = _corner_drag.scale
		var s := clampf((p - _corner_drag.anchor).dot(d0) / d0.length_squared(),
			MIN_SIZE / start_scale, MAX_SIZE / start_scale)
		var anchor: Vector3 = _corner_drag.anchor
		_target = Transform3D(Basis(), anchor) * Transform3D(Basis().scaled(Vector3.ONE * s), Vector3.ZERO) \
			* Transform3D(Basis(), -anchor) * _corner_drag.xform
		_has_target = true
	elif _grabbers.size() == 1:
		_target = _hand_pose(_grabbers[0]) * _grab_offset
		_has_target = true
	elif _grabbers.size() == 2:
		var a := _pinch_point(_grabbers[0])
		var b := _pinch_point(_grabbers[1])
		var mid := (a + b) * 0.5
		var v := b - a
		var start_scale: float = _two.scale
		var s := clampf(maxf(a.distance_to(b), 0.01) / _two.dist, MIN_SIZE / start_scale, MAX_SIZE / start_scale)
		var dyaw := atan2(v.x, v.z) - float(_two.yaw)
		var t := Transform3D(Basis(Vector3.UP, dyaw).scaled(Vector3.ONE * s), Vector3.ZERO)
		_target = Transform3D(Basis(), mid) * t * Transform3D(Basis(), -_two.mid) * _two.xform
		_has_target = true
	if _has_target:
		_track_target_motion(delta)
		_ease_toward_target(delta)


## While a hand drives the cube: how fast its target moves and turns
## (smoothed over ~50 ms), for _coast_target.
func _track_target_motion(delta: float) -> void:
	var dt := maxf(delta, 1e-4)
	var frame := Engine.get_process_frames()
	if _target_frame == frame - 1:
		var kv := 1.0 - exp(-dt / 0.05)
		var dq := (_target.basis.get_rotation_quaternion() * _target_prev.basis.get_rotation_quaternion().inverse()).normalized()
		var ang := dq.get_angle()
		var w := Vector3.ZERO
		if ang > 1e-5:
			if ang > PI:
				ang -= TAU
			w = dq.get_axis() * ang / dt
		_target_vel = _target_vel.lerp((_target.origin - _target_prev.origin) / dt, kv)
		_target_ang_vel = _target_ang_vel.lerp(w, kv)
	else:
		_target_vel = Vector3.ZERO
		_target_ang_vel = Vector3.ZERO
	_target_prev = _target
	_target_frame = frame


## The grabbing hand dropped out of tracking (the Aura loses a hand whose
## palm turns to the face: no data at all, nothing to follow): keep moving
## and turning the target as the hand was, slowing over GRAB_COAST_TAU, so
## a turn carries on through the gap instead of stopping dead.
func _coast_target(delta: float) -> void:
	if _target_vel.length() < 0.002 and _target_ang_vel.length() < 0.02:
		return
	var w := _target_ang_vel * delta
	var spin := Basis(w.normalized(), w.length()) if w.length() > 1e-6 else Basis()
	var o := _target.origin
	var sc := _target.basis.get_scale()
	var rot := (spin * _target.basis.orthonormalized()).orthonormalized()
	_target = Transform3D(rot.scaled(sc), o + _target_vel * delta)
	var decay := exp(-delta / GRAB_COAST_TAU)
	_target_vel *= decay
	_target_ang_vel *= decay
	_target_frame = -10   # motion restarts from zero when the hand is back


func _release_cube(h: XRNode3D) -> void:
	_has_target = false   # stop where it is, no glide
	_held.erase(h)
	_since_resume.erase(h)
	_grabbers.erase(h)
	_grab_gap.erase(h)
	_corner_of.erase(h)


func _latched(h: XRNode3D) -> bool:
	return bool((_grab_gap.get(h, {}) as Dictionary).get("latched", false))


## Lets go of cube grabs whose fingers are opening or whose pinch is
## missing (a hand that dropped out of tracking is held for GRAB_LOST_HOLD
## in case it comes back, and that used to block the other hand: no world
## drag, and a frozen two-hand grab on the cube), and world drags that are
## paused, so a fresh pinch by the other hand starts clean. True if any.
func _drop_stale_holds() -> bool:
	var any := false
	for g in _grabbers.duplicate():
		if _latched(g) or _held.has(g):
			print("grab %s: released (other hand took over)" % g.name)
			_release_cube(g)
			any = true
	for w in _world_hands.duplicate():
		if _world_pause.has(w) or _latched(w):
			print("world drag %s: released (other hand took over)" % w.name)
			_world_hands.erase(w)
			_world_pause.erase(w)
			_grab_gap.erase(w)
			_begin_world_drag()
	return any


## True once a pinching hand's fingers start to part, before the pinch itself
## is off (its debounce, ~0.3 s, and the tips must part 30 mm on the Aura).
## Letting go = the fingertip gap is GRAB_OPEN_MM wider than its tightest
## during this grab AND widening faster than GRAB_OPEN_SPEED: a release
## snaps open, while a held pinch that relaxes after a hard squeeze drifts
## slowly (that alone used to freeze drags mid-pinch). Once tripped it holds
## until the fingers close again, or settle (barely moving for
## GRAB_SETTLE_SEC) with the pinch still on. State per hand in _grab_gap.
func _letting_go(h: XRNode3D, delta: float) -> bool:
	var opening: bool = h.has_method("is_opening") and h.is_opening()
	if not h.has_method("tip_gap_mm"):
		return opening
	var gap: float = h.tip_gap_mm()
	var st: Dictionary = _grab_gap.get(h, {})
	if gap < 0.0:
		return opening or bool(st.get("latched", false))
	var frame := Engine.get_process_frames()
	var q := h.global_basis.get_rotation_quaternion()
	if st.is_empty():
		st = {"tight": gap, "prev": gap, "vel": 0.0, "latched": false, "still": 0.0, "frame": frame,
			"q": q, "twist": 0.0}
		_grab_gap[h] = st
	if int(st.frame) != frame - 1:
		st.prev = gap   # missed frames (hand out of view, tips unreadable): no speed from the gap
		st.vel = 0.0
		st.q = q
		st.twist = 0.0
	st.frame = frame
	var raw := (gap - float(st.prev)) / maxf(delta, 1e-3)
	st.prev = gap
	st.vel = lerpf(float(st.vel), raw, 0.5)
	# How fast the hand is turning (rad/s, smoothed). A fast wrist turn makes
	# the fingertip readings jump, which looks just like fingers opening (the
	# cube froze mid-twist with the pinch still on), and nobody lets go
	# mid-twist: while turning fast, the gap test is ignored.
	var ang := (st.q as Quaternion).angle_to(q)
	st.q = q
	st.twist = lerpf(float(st.twist), ang / maxf(delta, 1e-3), 0.6)
	if float(st.twist) > GRAB_TWIST_SPEED:
		if st.latched:
			print("grab %s: opening cancelled - hand turning %.1f rad/s" % [h.name, st.twist])
		st.latched = false
		st.tight = minf(float(st.tight), gap)
		return opening
	if st.latched:
		st.still = float(st.still) + delta if absf(st.vel) < GRAB_SETTLE_SPEED else 0.0
		if gap <= float(st.tight) + GRAB_OPEN_MM or st.still > GRAB_SETTLE_SEC:
			st.latched = false   # closed again, or settled into a looser pinch
			st.tight = gap
	else:
		# The tightest gap also creeps back up, so one low misread of the
		# joints can't leave the pinch looking wide for the rest of the grab.
		st.tight = minf(float(st.tight) + GRAB_GAP_RECOVER * delta, gap)
		if gap > float(st.tight) + GRAB_OPEN_MM and st.vel > GRAB_OPEN_SPEED:
			st.latched = true
			st.still = 0.0
			print("grab %s: fingers opening (gap %.0f mm, tightest %.0f, %.0f mm/s, turning %.1f rad/s)" % [
				h.name, gap, st.tight, st.vel, st.twist])
	return opening or st.latched


# ---------------------------------------------------------------- world drag
# A pinch in free space (not on the cube) grabs the whole experience: one
# hand moves it and turns it about the pinch as the hand turns, two hands
# move it with their midpoint and turn it with the line between them. Only
# yaw: the layout stays level.

## Pinch point and yaw of the hands dragging the world, as a level transform.
func _world_anchor() -> Transform3D:
	if _world_hands.size() >= 2:
		var a := _pinch_point(_world_hands[0])
		var b := _pinch_point(_world_hands[1])
		var v := b - a
		return Transform3D(Basis(Vector3.UP, atan2(v.x, v.z)), (a + b) * 0.5)
	var h: XRNode3D = _world_hands[0]
	var f := -h.global_basis.z
	return Transform3D(Basis(Vector3.UP, atan2(-f.x, -f.z)), _pinch_point(h))


func _begin_world_drag() -> void:
	if _world_hands.is_empty():
		_world_armed = false
		return
	var anchor := _world_anchor()
	_world_from = anchor.affine_inverse() * _drag_node.global_transform
	if not _world_armed:
		_world_start = anchor   # the deadzone is measured from here
		_world_hold = 0.0


func _update_world_drag(delta: float) -> void:
	# A hand whose pinch drops out (tracking loss, a flicker, fingers that
	# read open for a moment) pauses the drag rather than ending it: the
	# layout holds still and, if the pinch comes back, carries on from
	# where the hand is then (re-anchored, so nothing jumps). The drag ends
	# once the pinch has been off GRAB_OPEN_RELEASE with the hand in view,
	# or the hand has been out of tracking WORLD_LOST_HOLD.
	var changed := false
	for h in _world_hands.duplicate():
		var tracked: bool = h.visible and (not h.has_method("is_tracked") or h.is_tracked())
		var pinching: bool = tracked and h.get("gesture") == "Index Pinch"
		# Seconds in view since the hand was last lost: just after it comes
		# back its joints read junk, so the fingers-opening test waits.
		var seen: float = 0.0 if not tracked else float(_world_seen.get(h, INF)) + delta
		_world_seen[h] = seen
		var lg: bool = tracked and _letting_go(h, delta) and seen > GRAB_RETURN_GRACE
		if lg and not pinching:
			# Fingers opened and the pinch is off: let go now (no extra wait).
			print("world drag %s: released (fingers opened)" % h.name)
			_world_hands.erase(h)
			_world_pause.erase(h)
			_grab_gap.erase(h)
			changed = true
			continue
		# Fingers opening but the pinch still on: hold still for now; a fast
		# turn of the hand makes the tips read jumpy, so it may carry on.
		var active: bool = pinching and not lg
		var st: Dictionary = _world_pause.get(h, {"open": 0.0, "lost": 0.0})
		if active:
			if _world_pause.has(h):
				print("world drag %s: resumed after %.2f s open, %.2f s lost" % [h.name, st.open, st.lost])
				_world_pause.erase(h)
				changed = true   # re-anchor on the hand's current pose
			continue
		if not _world_pause.has(h):
			print("world drag %s: paused (tracked=%s pinching=%s)" % [h.name, tracked, pinching])
		_world_pause[h] = st
		if not tracked:
			st.lost += delta
		elif not pinching:
			st.open += delta
		if st.open > GRAB_OPEN_RELEASE or st.lost > WORLD_LOST_HOLD:
			print("world drag %s: released" % h.name)
			_world_hands.erase(h)
			_world_pause.erase(h)
			_grab_gap.erase(h)
			changed = true
	if changed:
		_begin_world_drag()
	if _world_hands.is_empty() or not _world_pause.is_empty():
		_world_coast(delta)   # nothing dragging, or a dragging hand is paused
		return
	var anchor := _world_anchor()
	# Guard against stray pinches (a hand closing while tapping buttons or
	# resting): the pinch must be held WORLD_ARM_SEC and the hand moved
	# WORLD_DEADZONE_M or turned WORLD_DEADZONE_DEG before anything moves.
	# The anchor stays where the pinch began, so once armed the layout
	# eases onto the hand with no lost motion.
	if not _world_armed:
		_world_hold += delta
		var moved := anchor.origin.distance_to(_world_start.origin)
		var turned := rad_to_deg(anchor.basis.get_rotation_quaternion().angle_to(_world_start.basis.get_rotation_quaternion()))
		if _world_hold < WORLD_ARM_SEC or (moved < WORLD_DEADZONE_M and turned < WORLD_DEADZONE_DEG):
			_world_coast(delta)
			return
		_world_armed = true
	var target := anchor * _world_from
	var cur := _drag_node.global_transform
	var k := 1.0 - exp(-WORLD_SMOOTH * delta)
	var q := cur.basis.get_rotation_quaternion().slerp(target.basis.get_rotation_quaternion(), k)
	var next := Transform3D(Basis(q), cur.origin.lerp(target.origin, k))
	_drag_node.global_transform = next
	# Track how fast the layout is moving and turning (smoothed over ~50 ms)
	# so that letting go glides it to a stop instead of halting dead.
	var dt := maxf(delta, 1e-4)
	var kv := 1.0 - exp(-dt / 0.05)
	var dyaw := wrapf(next.basis.get_euler().y - cur.basis.get_euler().y, -PI, PI)
	_world_vel = _world_vel.lerp((next.origin - cur.origin) / dt, kv)
	_world_yaw_vel = lerpf(_world_yaw_vel, dyaw / dt, kv)
	_world_pivot = anchor.origin


## After a world drag lets go (or pauses), the layout carries on with the
## drag's last motion and eases to a stop over ~WORLD_COAST_TAU, turning
## about the point the hands were holding. Gone in a fraction of a second,
## so placement stays where the hand left it, give or take a few cm.
func _world_coast(delta: float) -> void:
	if not _grabbers.is_empty():
		_world_vel = Vector3.ZERO   # the cube is being held: don't move it from under the hand
		_world_yaw_vel = 0.0
		return
	if _world_vel.length() < 0.003 and absf(_world_yaw_vel) < 0.01:
		_world_vel = Vector3.ZERO
		_world_yaw_vel = 0.0
		return
	var turn := Transform3D(Basis(Vector3.UP, _world_yaw_vel * delta), Vector3.ZERO)
	var about := Transform3D(Basis(), _world_pivot) * turn * Transform3D(Basis(), -_world_pivot)
	var step := _world_vel * delta
	_drag_node.global_transform = Transform3D(Basis(), step) * about * _drag_node.global_transform
	_world_pivot += step
	var decay := exp(-delta / WORLD_COAST_TAU)
	_world_vel *= decay
	_world_yaw_vel *= decay


## Moves, turns and scales the cube a frame-rate-independent fraction of the
## way to _target (exponential smoothing), so the pinch drags it on a soft
## spring and hand-tracking jitter is filtered out. After release it glides
## to the last target and stops.
func _ease_toward_target(delta: float) -> void:
	# Just after a grabbing hand comes back from a tracking dropout, ease
	# slowly: the hand has usually turned meanwhile, and catching up at the
	# normal rate reads as a snap. Ramps back to normal over GRAB_RESUME_SEC.
	var smooth := GRAB_SMOOTH
	for h in _grabbers:
		var t := float(_since_resume.get(h, INF))
		if t < GRAB_RESUME_SEC:
			smooth = minf(smooth, lerpf(GRAB_RESUME_SMOOTH, GRAB_SMOOTH, t / GRAB_RESUME_SEC))
	var a := 1.0 - exp(-smooth * delta)
	var cur := vol_root.global_transform
	var cur_s := cur.basis.get_scale().x
	var tgt_s := _target.basis.get_scale().x
	var q := cur.basis.get_rotation_quaternion().slerp(_target.basis.get_rotation_quaternion(), a)
	var sc := lerpf(cur_s, tgt_s, a)
	var pos := cur.origin.lerp(_target.origin, a)
	vol_root.global_transform = Transform3D(Basis(q).scaled(Vector3.ONE * sc), pos)
	if _grabbers.is_empty() and pos.distance_to(_target.origin) < 0.0005 \
			and absf(sc - tgt_s) < 0.0005 and q.angle_to(_target.basis.get_rotation_quaternion()) < 0.002:
		vol_root.global_transform = _target
		_has_target = false


func _begin_grab() -> void:
	_update_bounds_colour()
	if _grabbers.size() == 1:
		var base := _grab_base()
		_grab_offset = _hand_pose(_grabbers[0]).affine_inverse() * base
		var c := int(_corner_of[_grabbers[0]])
		if c >= 0:
			var corner := base * _corner(c)
			_corner_drag = {"anchor": base * _corner(7 - c), "corner": corner,
				"offset": corner - _pinch_point(_grabbers[0]), "xform": base,
				"scale": base.basis.get_scale().x}
	elif _grabbers.size() == 2:
		var a := _pinch_point(_grabbers[0])
		var b := _pinch_point(_grabbers[1])
		var v := b - a
		_two = {"mid": (a + b) * 0.5, "dist": maxf(a.distance_to(b), 0.01), "yaw": atan2(v.x, v.z),
			"xform": _grab_base(), "scale": _grab_base().basis.get_scale().x}
