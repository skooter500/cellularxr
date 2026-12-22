extends XRCamera3D

var distance_in_front = -3


@export var spawn_in_front:Node3D
@export var boid:Node3D

## Re-run center() by itself when head tracking comes back after a loss
## or the head pose jumps. Only acts on the Android XR runtime (the XREAL
## Aura): in a busy room its tracking drops out and returns in a NEW
## tracking space, leaving the instruments wherever the old one put them,
## and the runtime sends no recenter for it. The watching and the
## "XRTRACK" log lines run on every runtime.
@export var auto_recenter := true

const LOSS_MIN_SEC := 1.0     # a loss shorter than this is a blip: no recenter unless the pose jumped
const JUMP_M := 0.3           # head moved this far in one frame: not a person, a tracking-space change
const SETTLE_SEC := 0.5       # tracking must be good this long before the recenter
const RUNTIME_RECENTER_MSEC := 250  # a jump this soon after pose_recentered is the runtime's own recenter

var _head: XRPositionalTracker
var _auto_runtime := false
var _tracking_ok := true
var _lost_for := 0.0
var _ok_for := 0.0
var _pending := false
var _have_pos := false
var _last_pos := Vector3.ZERO
var _recentered_msec := -100000

## Metres added to the height the instruments are placed at, relative to
## the head. Everything in the experience hangs off `spawn_in_front`, and
## takes and automations are stored relative to it, so this one number
## raises or lowers all of it together.
# The + / - buttons' "zero". One button step (6 cm) below the first
# default of -0.1: on the headset the old "-1" was the height that felt
# right.
const DEFAULT_HEIGHT_OFFSET := -0.16
# The offset the hologram take's head height was matched to. The head
# stays there whatever the default or the buttons do (tutorial_teacher).
const HEAD_HEIGHT_OFFSET := -0.1
@export var height_offset := DEFAULT_HEIGHT_OFFSET

const HEIGHT_OFFSET_LIMIT := 0.6
const HEIGHT_MOVE_SEC := 1.5
var _height_tween: Tween
var _height_goal_y := 0.0

## Raises (or lowers) everything by `delta` metres on the spot, without
## re-centring, and keeps the new offset for later recentres. Returns the
## offset now in force.
func nudge_height(delta: float) -> float:
	var target: float = clampf(height_offset + delta, -HEIGHT_OFFSET_LIMIT, HEIGHT_OFFSET_LIMIT)
	if spawn_in_front:
		# A move still under way is finished from where it was heading.
		var from_y: float = spawn_in_front.global_position.y
		if _height_tween and _height_tween.is_running():
			from_y = _height_goal_y
			_height_tween.kill()
		_height_goal_y = from_y + target - height_offset
		_park_hidden()
		_height_tween = create_tween()
		_height_tween.tween_property(spawn_in_front, "global_position:y", _height_goal_y, HEIGHT_MOVE_SEC) \
				.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)  # the flip's springy settle
		_height_tween.finished.connect(_unpark_hidden)
	height_offset = target
	return height_offset

## The hidden children of the anchor (in the lobby: the three sequencers,
## the samplers, the console - about 3,500 areas) sit out the springy move
## and are put in place once at its end. Carrying them through every frame
## of it was what held the Aura at 27 fps for the whole 1.5 s (logged),
## for things nobody can see. top_level detaches a node from its parent's
## motion and keeps it where it is; restoring the saved local transform
## afterwards lands it exactly where the parent now is.
var _parked: Dictionary = {}  # Node3D -> its local Transform3D

func _park_hidden() -> void:
	for c: Node in spawn_in_front.get_children():
		var n := c as Node3D
		if n and not n.visible and not _parked.has(n):
			_parked[n] = n.transform
			n.top_level = true

func _unpark_hidden() -> void:
	for n: Node3D in _parked:
		if is_instance_valid(n):
			n.top_level = false
			n.transform = _parked[n]
	_parked.clear()

func center():
	PerfLog.mark("center")
	if _height_tween:
		_height_tween.kill()  # center() places the anchor outright
	_unpark_hidden()
	# var y = spawn_in_front.global_position.y
	# print("Head pos" + str(global_position))
	var projected = global_basis.z
	projected.y = 0
	projected = projected.normalized()
	var in_front = global_position + (projected * distance_in_front)
	in_front.y += height_offset


	spawn_in_front.global_position = in_front
	# boid.global_position = in_front
	var y_rotation = global_basis.get_euler().y
	spawn_in_front.global_basis = Basis(Vector3.UP, y_rotation).scaled(spawn_in_front.scale)

func _ready() -> void:
	await get_tree().process_frame
	center()

func _on_pose_recentered() -> void:
	_recentered_msec = Time.get_ticks_msec()
	print("XRTRACK: pose_recentered from the runtime")

## Watches the head pose for a tracking loss or a jump and, once tracking
## has been good again for SETTLE_SEC, puts the instruments back in front
## of the head — what a manual recenter does.
func _process(delta: float) -> void:
	if _head == null:
		_head = XRServer.get_tracker(&"head") as XRPositionalTracker
		if _head == null:
			return
		var xr := XRServer.find_interface("OpenXR")
		if xr:
			if not xr.pose_recentered.is_connected(_on_pose_recentered):
				xr.pose_recentered.connect(_on_pose_recentered)
			var info: Dictionary = xr.get_system_info()
			var runtime_name := str(info.get("XRRuntimeName", ""))
			_auto_runtime = runtime_name.contains("Android XR")
			print("XRTRACK: runtime '%s', auto recenter %s" % [runtime_name, "on" if (auto_recenter and _auto_runtime) else "off"])
	var pose: XRPose = _head.get_pose(&"default")
	if pose == null:
		return
	var ok := pose.has_tracking_data and pose.tracking_confidence == XRPose.XR_TRACKING_CONFIDENCE_HIGH
	var pos := pose.transform.origin
	if _have_pos and delta < 0.1:
		var moved := pos.distance_to(_last_pos)
		if moved > JUMP_M:
			if Time.get_ticks_msec() - _recentered_msec <= RUNTIME_RECENTER_MSEC:
				print("XRTRACK: head jumped %.2f m with the runtime's recenter" % moved)
			else:
				print("XRTRACK: head jumped %.2f m in one frame (tracking %s)" % [moved, "ok" if ok else "lost"])
				_pending = true
				_ok_for = 0.0
	_last_pos = pos
	_have_pos = true

	if ok != _tracking_ok:
		_tracking_ok = ok
		if ok:
			print("XRTRACK: head tracking returned after %.1f s" % _lost_for)
			if _lost_for >= LOSS_MIN_SEC:
				_pending = true
		else:
			print("XRTRACK: head tracking lost (confidence %d)" % pose.tracking_confidence)
			_lost_for = 0.0
	if not ok:
		_lost_for += delta
		_ok_for = 0.0
		return
	_ok_for += delta
	if _pending and _ok_for >= SETTLE_SEC:
		_pending = false
		if auto_recenter and _auto_runtime:
			center()
			print("XRTRACK: auto recentered")
		else:
			print("XRTRACK: would auto recenter (off on this runtime)")
