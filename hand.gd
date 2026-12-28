extends XRNode3D

## One tracked hand ("left"/"right" under XROrigin3D). Everything that
## reacts to a pinch reads `gesture` off this node ("" or "Index Pinch") —
## pads, knobs, the motion/tutorial recorders — and the ghost hands
## (ghost_hand.gd) expose the same string, so nothing downstream cares
## where it comes from. There is no grab/fist gesture any more.
##
## Two sources, OR'ed together:
##
## 1. The runtime's pinch strength via XR_EXT_hand_interaction (Meta's
##    tuned hand model), read through a child XRController3D and turned
##    into a pinch with hysteresis (on above pinch_on, off below
##    pinch_off). Bound in openxr_action_map.tres (action "pinch"); the
##    profile is requested by xr/openxr/extensions/hand_interaction_profile.
##    Godot's tracker names for the two hands are "left_hand"/"right_hand"
##    (NOT the OpenXR path "/user/hand/left" — that was the first bug: the
##    controller never attached and read 0 forever). This path takes over
##    only once it has delivered a non-zero strength (`_runtime_live`);
##    until then the Hand Pose Detector addon's pose_started/pose_ended
##    signals drive `gesture` (desktop/headless, or a runtime without the
##    extension) — a fallback, not a second opinion.
##
## 2. The fingertips, from this node's own XR_EXT_hand_tracking tracker:
##    thumb tip to index tip within GEO_ON_MM for GEO_ON_SEC is a pinch.
##    This exists because the runtime's strength is built for pinches it
##    watched form: a hand that comes into view already pinched reads
##    ~0.4-0.7 on Quest 3 (under pinch_on) until the fingers reopen, so
##    the app sat in PLAY. The tips read 2-15 mm then, and switch it on.
##    They are always on duty, not just in a window after the hand
##    appears: the first fix armed only on entry, and a hand whose joints
##    went bad for a moment mid-pinch (or whose return the entry test
##    missed) had no way back.
##
## Release: a pinch the runtime confirmed (its strength crossed pinch_on)
## is the runtime's to end — once it lets go and the tips read open the
## gesture is off, no debounce (the two agree within a frame or two on a
## real release). A pinch only the fingertips saw ends when the tips stay
## open for GEO_OFF_SEC: the joints go garbage-open for a few tenths of a
## second when tracking degrades (logged: 30-50 mm with strength 0.1-0.3,
## then the hand re-acquired pinched), and if that outlasts the debounce
## the tips re-arm the moment they close again — a blip, never a stuck
## PLAY. Tips that can't be read (hand out of view, joints invalid) hold
## the pinch for GEO_LOST_SEC, so edge-of-view flicker doesn't drop it.
## "In view" is XRHandTracker.has_tracking_data plus the palm's tracked
## flag: Godot leaves the per-joint flags stale when the runtime reports
## the hand inactive, so the flags alone can miss a hand leaving — and
## its return. A confirmed pinch also holds through occlusion on its own
## (logged: strength 1.00 with the tips 25-70 mm apart) and `_pinching`
## keeps the gesture on whatever the tips say.
##
## Visuals are untouched: the hand mesh is still posed by XRHandModifier3D
## from XR_EXT_hand_tracking; this only decides the gesture.

const RUNTIME_ACTION_PINCH := "pinch"

const GEO_ON_MM := 16.0
const GEO_OFF_MM := 26.0
const GEO_ON_SEC := 0.05
const GEO_OFF_SEC := 0.3
const GEO_LOST_SEC := 0.4
const CARRY_RECENT_SEC := 0.1  # a pinch this recent when the hand leaves view is carried
# Between GEO_ON_MM and GEO_OFF_MM the tips alone decide nothing, so the
# runtime's strength breaks the tie: at or above GEO_ASSIST_STRENGTH the
# tips count as closed (a hand that enters view already pinched reads
# 0.4-0.7, under pinch_on, and its tips can read 17-25 mm pad-to-pad -
# "pinched off camera, still PLAY"), below GEO_SLACK_STRENGTH as open (a
# small release used to hold the pinch until the fingers parted 26 mm).
const GEO_ASSIST_STRENGTH := 0.35
const GEO_SLACK_STRENGTH := 0.2
const ENTRY_LOG_SEC := 0.25   # trace_entry: how long after entering view to report
# A runtime that never delivers a pinch strength (Android XR on the XREAL
# Aura, 2026-11-17: no "XR_EXT_hand_interaction supported" line in logcat,
# so until then the Hand Pose Detector addon alone drove `gesture` there -
# 10 mm to score, a 0.2 s hold, and it missed fast or palm-up pinches)
# leaves the fingertips as the only source, with no strength to break the
# tie in the middle band. They get wider thresholds to make up for it.
# Guesses, not measured on the device: tune from the "near miss" lines.
const SOLO_ON_MM := 22.0
const SOLO_OFF_MM := 30.0
const NO_RUNTIME_LOG_SEC := 5.0
# trace_entry: tips that dipped under NEAR_MM for NEAR_MIN_SEC without a
# pinch coming of it are reported once they part again.
const NEAR_MM := 40.0
const NEAR_MIN_SEC := 0.3
# A hand that stops being tracked freezes at its last pose (hidden by
# show_when_tracked, but hiding doesn't take an Area3D out of physics), so
# a fingertip left inside a pad never fires area_exited: the note rang
# until the hand came back and moved out. After this long out of view the
# fingertips' collision shapes are disabled, which makes Godot emit
# area_exited on everything they overlap (note off, knob released, hold
# cancelled); they come back the frame the hand is tracked again. It has
# to be the shape: turning the area's `monitorable` off emits nothing to
# the areas already overlapping it (checked headless). Shorter than
# GEO_LOST_SEC so the note lets go before the pinch does; long enough
# that edge-of-view flicker doesn't chop a held note.
const TOUCH_LOST_SEC := 0.25


@export_range(0.0, 1.0) var pinch_on := 0.75
@export_range(0.0, 1.0) var pinch_off := 0.5
## One logcat line per hand each time it comes into view (strength, tip
## distance, result) - for checking the pinched-on-entry case on a headset.
@export var trace_entry := false
## The hand mesh tints to this while pinching (PROGRAM) and back to its
## material's own colour (white) in PLAY, over TINT_SEC. Each hand gets
## its own copy of the shared hand material (trans.tres) at ready, so the
## two tint independently; only RGB is animated, alpha is left to whoever
## else fades the hand (the Learn ghosts' fade-in/out).
const PROGRAM_COLOR := Color(0.25, 0.9, 1.0)  # shared with the ghost hands (tutorial_teacher.gd)
const TINT_SEC := 0.15
@export var program_color := PROGRAM_COLOR
var _hand_mat: StandardMaterial3D
var _rest_rgb := Color.WHITE
var _tint_tween: Tween

var gesture: String

var _ctrl: XRController3D
var _runtime_supported := false
var _runtime_live := false   # runtime has produced a non-zero strength at least once
var _pinching := false       # runtime pinch, with hysteresis
var _confirmed := false      # runtime crossed pinch_on during this gesture
var _hand_tracker: XRHandTracker
var _geo := false            # fingertip pinch
var _in_view := false
var _closed_for := 0.0
var _open_for := 0.0
var _unknown_for := 0.0      # tips unreadable: out of view or joints invalid
var _since_on := INF         # seconds since `gesture` was last a pinch
var _view_for := 0.0         # seconds in view since the hand last appeared
var _tip_shapes: Array[CollisionShape3D] = []  # under this hand's finger_tip areas
var _seen := false           # tracked at least once (never release a hand that never was)
var _lost_for := 0.0         # seconds out of view
var _touch_released := false
var _no_runtime_for := 0.0   # seconds tracked with no runtime strength (for the one log line)
var _no_runtime_logged := false
var _near_for := 0.0         # trace: seconds the tips have been under NEAR_MM without a pinch
var _near_min := INF
var _near_strength := 0.0

func _ready() -> void:
	var side := "left" if name.to_lower().contains("left") else "right"
	_ctrl = XRController3D.new()
	_ctrl.name = "hand_interaction"
	_ctrl.tracker = "%s_hand" % side
	add_child(_ctrl)
	_hand_mat = claim_hand_material(self)
	if _hand_mat:
		_rest_rgb = _hand_mat.albedo_color
	for a: Node in find_children("*", "Area3D", true, false):
		if a.is_in_group("finger_tip"):
			for c: Node in a.get_children():
				if c is CollisionShape3D:
					_tip_shapes.append(c as CollisionShape3D)

## True while the runtime is tracking this hand (palm position tracked).
func is_tracked() -> bool:
	return _hand_in_view(_get_hand_tracker())


## True while a pinch is still on but the fingertips have read open for at
## least `sec`: the hand is letting go and `gesture` drops once the
## GEO_OFF_SEC debounce runs out. Lets a grab stop the moment the fingers
## part instead of carrying on through the debounce.
func is_opening(sec := 0.04) -> bool:
	return gesture != "" and _open_for >= sec


## One line on what the runtime reports for this hand (for the grab logs):
## tracking data, palm position/orientation valid+tracked, tips valid, gap.
func track_report() -> String:
	var ht := _get_hand_tracker()
	if ht == null:
		return "[no tracker]"
	var pf := ht.get_hand_joint_flags(XRHandTracker.HAND_JOINT_PALM)
	var F := XRHandTracker
	return "[data=%s palm pos v%d t%d rot v%d t%d tips v%d%d gap=%.0f gesture='%s']" % [
		ht.has_tracking_data,
		int(pf & F.HAND_JOINT_FLAG_POSITION_VALID != 0), int(pf & F.HAND_JOINT_FLAG_POSITION_TRACKED != 0),
		int(pf & F.HAND_JOINT_FLAG_ORIENTATION_VALID != 0), int(pf & F.HAND_JOINT_FLAG_ORIENTATION_TRACKED != 0),
		int(_joint_flag(ht, F.HAND_JOINT_THUMB_TIP, F.HAND_JOINT_FLAG_POSITION_VALID)),
		int(_joint_flag(ht, F.HAND_JOINT_INDEX_FINGER_TIP, F.HAND_JOINT_FLAG_POSITION_VALID)),
		tip_gap_mm(), gesture]


## Thumb-to-index fingertip gap in mm, or -1 when the tips can't be read.
func tip_gap_mm() -> float:
	return _tip_distance_mm(_get_hand_tracker())


## World-space midpoint of the thumb and index fingertips: where a pinch
## actually is. Unlike the index tip it barely moves as the fingers open,
## so a held object doesn't get dragged by the release. `fallback` when
## the tips can't be read.
func pinch_midpoint(fallback: Vector3) -> Vector3:
	var ht := _get_hand_tracker()
	if ht == null:
		return fallback
	var valid := XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID
	if not _joint_flag(ht, XRHandTracker.HAND_JOINT_THUMB_TIP, valid) \
			or not _joint_flag(ht, XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP, valid):
		return fallback
	var origin := get_parent() as XROrigin3D
	if origin == null:
		return fallback
	var mid := (ht.get_hand_joint_transform(XRHandTracker.HAND_JOINT_THUMB_TIP).origin
			+ ht.get_hand_joint_transform(XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP).origin) * 0.5
	return origin.global_transform * mid

func _hand_in_view(ht: XRHandTracker) -> bool:
	return ht != null and ht.has_tracking_data \
			and _joint_flag(ht, XRHandTracker.HAND_JOINT_PALM, XRHandTracker.HAND_JOINT_FLAG_POSITION_TRACKED)

## Lets go of whatever the fingertips touch once the hand has been
## untracked for TOUCH_LOST_SEC (see the constant). Runs every frame,
## whichever source drives `gesture`.
func _update_touch(delta: float) -> void:
	if _hand_in_view(_get_hand_tracker()):
		_seen = true
		_lost_for = 0.0
		if _touch_released:
			_touch_released = false
			for shape in _tip_shapes:
				shape.set_deferred("disabled", false)
		return
	if not _seen:
		return
	_lost_for += delta
	if _lost_for < TOUCH_LOST_SEC or _touch_released:
		return
	_touch_released = true
	for shape in _tip_shapes:
		shape.set_deferred("disabled", true)

func _process(delta: float) -> void:
	_update_touch(delta)
	if not _runtime_supported:
		var xr := XRServer.find_interface("OpenXR")
		if xr and xr.is_initialized() and xr.has_method("is_hand_interaction_supported") and xr.is_hand_interaction_supported():
			_runtime_supported = true
			print("hand.gd %s: XR_EXT_hand_interaction supported, waiting for input on %s" % [name, _ctrl.tracker])
	var pinch := _ctrl.get_float(RUNTIME_ACTION_PINCH) if _runtime_supported else 0.0
	if not _runtime_live and pinch > 0.0:
		_runtime_live = true
		print("hand.gd %s: runtime pinch live (pinch=%.2f)" % [name, pinch])
	# The fingertips don't wait for the runtime: once this hand has been
	# tracked they drive `gesture` with or without a strength. Only a hand
	# that has never been tracked (desktop, headless) is left to the addon.
	if not _runtime_live and not _seen:
		return
	if not _runtime_live and not _no_runtime_logged:
		_no_runtime_for += delta
		if _no_runtime_for >= NO_RUNTIME_LOG_SEC:
			_no_runtime_logged = true
			print("hand.gd %s: no runtime pinch strength (hand interaction supported=%s) - fingertips only" % [name, _runtime_supported])
	_apply_strength(pinch, delta)

func _apply_strength(pinch: float, delta: float = 0.0) -> void:
	_pinching = pinch >= pinch_on if not _pinching else pinch > pinch_off
	if _pinching:
		_confirmed = true

	var ht := _get_hand_tracker()
	var in_view := _hand_in_view(ht)
	var mm := _tip_distance_mm(ht) if in_view else -1.0
	var left := _in_view and not in_view
	_in_view = in_view

	# With no runtime strength there is nothing to break the tie between
	# the two distances: the band is wider and inside it the pinch holds.
	var on_mm := GEO_ON_MM if _runtime_live else SOLO_ON_MM
	var off_mm := GEO_OFF_MM if _runtime_live else SOLO_OFF_MM
	var between := mm > on_mm and mm <= off_mm
	var closed := (mm >= 0.0 and mm <= on_mm) or (_runtime_live and between and pinch >= GEO_ASSIST_STRENGTH)
	var open := mm > off_mm or (_runtime_live and between and pinch < GEO_SLACK_STRENGTH)
	_closed_for = _closed_for + delta if closed else 0.0
	_open_for = _open_for + delta if open else 0.0
	_unknown_for = _unknown_for + delta if mm < 0.0 else 0.0

	if _geo:
		if open and (_open_for >= GEO_OFF_SEC or (_confirmed and not _pinching)):
			_set_geo(false)
		elif _unknown_for >= GEO_LOST_SEC:
			_set_geo(false)
	elif _closed_for >= GEO_ON_SEC:
		_set_geo(true)
	elif left and _since_on <= CARRY_RECENT_SEC:
		_set_geo(true)  # left view pinched: carry it through the gap

	var new_gesture := "Index Pinch" if (_pinching or _geo) else ""
	_since_on = 0.0 if new_gesture != "" else _since_on + delta
	if new_gesture != gesture:
		gesture = new_gesture
		_update_label()
		if gesture == "":
			_confirmed = false

	if trace_entry:
		if gesture == "" and mm >= 0.0 and mm < NEAR_MM:
			_near_for += delta
			_near_min = minf(_near_min, mm)
			_near_strength = maxf(_near_strength, pinch)
		else:
			if gesture == "" and _near_for >= NEAR_MIN_SEC:
				print("hand.gd %s: near miss: tips min=%.1f mm for %.1f s, strength max=%.2f" % [
						name, _near_min, _near_for, _near_strength])
			_near_for = 0.0
			_near_min = INF
			_near_strength = 0.0
		var before := _view_for
		_view_for = _view_for + delta if in_view else 0.0
		if before < ENTRY_LOG_SEC and _view_for >= ENTRY_LOG_SEC:
			print("hand.gd %s: entered view: strength=%.2f tips=%.1f mm -> %s" % [
					name, pinch, mm, "Program" if gesture != "" else "Play"])

func _set_geo(on: bool) -> void:
	_geo = on
	_closed_for = 0.0
	_open_for = 0.0
	_unknown_for = 0.0

func _get_hand_tracker() -> XRHandTracker:
	# Re-fetched while the cached one has no data: if the runtime replaces
	# the tracker object, a cached reference would read "out of view" forever.
	if _hand_tracker == null or not _hand_tracker.has_tracking_data:
		_hand_tracker = XRServer.get_tracker(tracker) as XRHandTracker
	return _hand_tracker

func _joint_flag(ht: XRHandTracker, joint: XRHandTracker.HandJoint, flag: int) -> bool:
	return (ht.get_hand_joint_flags(joint) & flag) != 0

## Thumb tip to index tip in millimetres, or -1 if either isn't valid.
func _tip_distance_mm(ht: XRHandTracker) -> float:
	if ht == null:
		return -1.0
	var valid := XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID
	if not _joint_flag(ht, XRHandTracker.HAND_JOINT_THUMB_TIP, valid) \
			or not _joint_flag(ht, XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP, valid):
		return -1.0
	var thumb := ht.get_hand_joint_transform(XRHandTracker.HAND_JOINT_THUMB_TIP).origin
	var index := ht.get_hand_joint_transform(XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP).origin
	return thumb.distance_to(index) * 1000.0

func _update_label() -> void:
	$gesture.text = "Program" if gesture == "Index Pinch" else "Play"
	if _hand_mat:
		_tint_tween = tint_rgb(self, _hand_mat, program_color if gesture == "Index Pinch" else _rest_rgb, _tint_tween)

## The first MeshInstance3D under `root` with a StandardMaterial3D
## override gets its own duplicate of it (the scenes share one
## trans.tres between both hands), which is returned. Also used by
## tutorial_teacher.gd for the ghost hands.
static func claim_hand_material(root: Node) -> StandardMaterial3D:
	for n: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var mat := mi.get_surface_override_material(0)
		if mat is StandardMaterial3D:
			var own := (mat as StandardMaterial3D).duplicate() as StandardMaterial3D
			mi.set_surface_override_material(0, own)
			return own
	return null

## Tween a material's colour (RGB only — alpha stays whatever it is at
## each step) to `rgb` over TINT_SEC, replacing `previous` if it's running.
static func tint_rgb(owner: Node, mat: StandardMaterial3D, rgb: Color, previous: Tween) -> Tween:
	if previous and previous.is_valid():
		previous.kill()
	var from: Color = mat.albedo_color
	var tw := owner.create_tween()
	tw.tween_method(func(t: float) -> void:
		var c: Color = mat.albedo_color
		var m := from.lerp(rgb, t)
		mat.albedo_color = Color(m.r, m.g, m.b, c.a), 0.0, 1.0, TINT_SEC)
	return tw

# --- Fallback: Hand Pose Detector addon (scene-connected signals) ---
# Only its "Index Pinch" pose counts; the set's other poses are ignored.

func _on_hand_pose_detector_pose_started(p_name: String) -> void:
	if _runtime_live or _seen or p_name != "Index Pinch":
		return
	gesture = p_name
	_update_label()

func _on_hand_pose_detector_pose_ended(_p_name: String) -> void:
	if _runtime_live or _seen:
		return
	gesture = ""
	_update_label()
