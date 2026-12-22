class_name HoloButton

extends Area3D

const RIM := preload("res://rim_material.gd")

@export var in_color:Color
@export var out_color:Color
@export var use_random_colors:bool = true

enum BType {IN_OUT, TOGGLE}

@export var btype:BType = BType.IN_OUT

enum State {ON, OFF}

@export var state : State = State.OFF

# Cached ancestor exposing `is_flipping` (the owning Sequencer, if any) —
# see analog.gd for the matching gate on knobs. Without this, a button's own
# color-flash/toggle logic here (which doesn't go through the Sequencer's
# gated _on_..._area_entered handlers) could still fire mid flip or
# minimize/restore.
var _flip_gate: Node = null

func _find_flip_gate() -> Node:
	var node: Node = self
	for i in range(10):
		var p = node.get_parent()
		if p == null:
			break
		node = p
		if "is_flipping" in node:
			return node
	return null

func _ready() -> void:
	_flip_gate = _find_flip_gate()
	if use_random_colors:
		var pair := Palette.pair_for_node(self)
		in_color = pair["in"]
		out_color = pair["out"]
	$MeshInstance3D.set_surface_override_material(0, RIM.make(out_color, $MeshInstance3D.mesh))

func apply_colors() -> void:
	$MeshInstance3D.get_surface_override_material(0).albedo_color = out_color

# --- Countdown bars ---
# Every hold button (Clear, Flip, Play/Home, Learn/Home, Record, Developer)
# shows how far along the hold is as a thin bar under the cube, filling
# left to right from empty to the cube's full width (a draining version
# was tried and looked worse), in whatever colour the cube shows right now (a momentary button flashes to in_color while
# touched, a toggle like Learn/Record keeps its state colour — the bar
# always matches the cube, not a fixed in_color, which read as the
# complementary hue on toggles), instead of counting down tenths in its
# label. The owner drives it each frame with
# set_hold_progress(elapsed / HOLD_SEC) and clears it when the hold fires
# or the finger leaves. A second bar of the same make, one row lower,
# shows a longer countdown the button is the face of — the Learn demo's
# progress while it reads "Home" (set_counter_fraction, 0 = just started,
# filling to 1 = done) — so a hold on top of it has its own bar. Built lazily
# (most buttons never hold), a unit BoxMesh scaled per frame so the rim
# shader's edge stays a constant width.
## The bar fills left to right *as the player sees it*: each layout checks
## whether the button's local +X points along the camera's right and
## anchors the empty end accordingly. A fixed per-button side was tried
## first (the console is faced from its −Z side, so local +X read
## backwards there) and broke again the moment the console was flipped,
## or looked at from behind. With no camera (headless) it fills toward +X.
const HOLD_BAR_HEIGHT := 0.006  # metres, local to the button
const HOLD_BAR_GAP := 0.004     # between the cube's bottom face and the bar, and between bars
var _hold_bar: MeshInstance3D
var _counter_bar: MeshInstance3D

## `progress` is elapsed / hold length: the bar fills as it rises.
func set_hold_progress(progress: float) -> void:
	if _hold_bar == null:
		_hold_bar = _make_bar("hold_bar")
	_layout_bar(_hold_bar, progress, 0)

func clear_hold_progress() -> void:
	if _hold_bar:
		_hold_bar.visible = false

## A longer countdown shown under the hold bar: `progress` 0 = empty, 1 = full/done.
func set_counter_fraction(progress: float) -> void:
	if _counter_bar == null:
		_counter_bar = _make_bar("counter_bar")
	_layout_bar(_counter_bar, progress, 1)

func clear_counter() -> void:
	if _counter_bar:
		_counter_bar.visible = false

## Sizes `bar` to `fraction` of the cube's width, left edge fixed under the
## cube's left face, `row` bars down from the cube, in the cube's colour.
func _layout_bar(bar: MeshInstance3D, fraction: float, row: int) -> void:
	var f := clampf(fraction, 0.0, 1.0)
	var cube_mat: Material = $MeshInstance3D.get_surface_override_material(0)
	if cube_mat and RIM.has_albedo(cube_mat):
		bar.get_surface_override_material(0).albedo_color = cube_mat.albedo_color
	var cube: Vector3 = _cube_size()
	var w := cube.x * f
	bar.scale = Vector3(maxf(w, 0.0005), HOLD_BAR_HEIGHT, cube.z)
	var y := -cube.y * 0.5 - HOLD_BAR_GAP - HOLD_BAR_HEIGHT * 0.5 - row * (HOLD_BAR_HEIGHT + HOLD_BAR_GAP)
	var x := (-cube.x * 0.5 + w * 0.5) if _plus_x_is_viewers_right() else (cube.x * 0.5 - w * 0.5)
	bar.position = Vector3(x, y, 0.0)
	bar.visible = f > 0.0

func _plus_x_is_viewers_right() -> bool:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null:
		return true
	return global_transform.basis.x.dot(cam.global_transform.basis.x) >= 0.0

func _make_bar(bar_name: String) -> MeshInstance3D:
	var bar := MeshInstance3D.new()
	bar.name = bar_name
	var mesh := BoxMesh.new()  # unit box; scale does the sizing
	bar.mesh = mesh
	bar.set_surface_override_material(0, RIM.make(in_color, mesh))
	bar.visible = false
	add_child(bar)
	return bar

func _cube_size() -> Vector3:
	var m: Mesh = $MeshInstance3D.mesh
	return (m as BoxMesh).size if m is BoxMesh else Vector3(0.06, 0.06, 0.06)

# Record buttons (those hosting a motion_recorder) must not react to the
# replayed tip circles, or a recorded reach toward the button would
# retrigger it on playback.
func _ignores(area: Area3D) -> bool:
	if not has_node("motion_recorder"):
		return false
	var node: Node = area
	for i in range(5):
		node = node.get_parent()
		if node == null:
			return false
		if node is ReplayTip:
			return true
	return false

func _on_area_entered(area: Area3D) -> void:
	if not area.is_in_group("finger_tip"):
		return
	if _ignores(area):
		return
	if _flip_gate and _flip_gate.is_flipping:
		return
	PerfLog.mark("button " + str(name))

	if btype == BType.IN_OUT:
		$MeshInstance3D.get_surface_override_material(0).albedo_color = in_color 
	elif btype == BType.TOGGLE:
		if state == State.OFF:
			turn_on()
		else:
			turn_off()

	pass # Replace with function body.


func turn_on():
	state = State.ON
	$MeshInstance3D.get_surface_override_material(0).albedo_color = in_color 
	
func turn_off():
	state = State.OFF
	$MeshInstance3D.get_surface_override_material(0).albedo_color = out_color 

func _on_area_exited(area: Area3D) -> void:
	if not area.is_in_group("finger_tip"):
		return
	if _ignores(area):
		return
	if btype == BType.IN_OUT:
		$MeshInstance3D.get_surface_override_material(0).albedo_color = out_color	
	pass # Replace with function body.
