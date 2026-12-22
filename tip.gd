extends Area3D

# Hand-tracking bones report a default pose (often near the origin) before
# real tracking data arrives, which can momentarily sweep this fingertip
# through UI elements it was never actually near — silently "touching"
# whatever sits there (e.g. dragging a knob to 0). Centralized fix: make the
# fingertip itself undetectable for a moment after startup, rather than
# patching every script that reacts to a finger_tip touch.
const IGNORE_STARTUP_SEC := 1.0

func _ready() -> void:
	monitorable = false
	get_tree().create_timer(IGNORE_STARTUP_SEC).timeout.connect(func(): monitorable = true)
