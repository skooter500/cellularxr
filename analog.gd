extends Area3D

const RIM := preload("res://rim_material.gd")

var hand: Node3D = null
var grab_offset: float = 0
var start_local: float = 0
var end_local: float = 0
var previous_value: float = 0





@export var value: float = 0
@export var height: float = 0.5
@export var min: float = 0
@export var max: float = 1
@export var whole: bool = false
## Label shows whole numbers but `value` (and value_changed) stays
## continuous — for knobs whose readout is a 0–10 scale but whose effect
## should sweep smoothly (the filters). `whole` rounds the value itself and
## is for knobs that are genuinely integer (steps, transpose, tempo...).
@export var label_whole: bool = false
## The label shows value × this; `value` itself is untouched. Lets a knob
## that works on 0–1 (delay/reverb/chorus mix) read 0–10 like its
## neighbours without touching its effect script or saved sessions.
@export var label_scale: float = 1.0
@export var in_color: Color
@export var out_color: Color
@export var use_random_colors: bool = true

signal value_changed(new_value: float)

@onready var collision_shape = $CollisionShape3D

var default_shape_size: Vector3

# Cached ancestor exposing `is_flipping` (the owning Sequencer, if any) —
# walked up once at ready so a grabbed knob stops tracking/emitting
# value_changed while its panel is mid flip or minimize/restore. Sequencer
# already uses is_flipping to gate its own button handlers during those
# animations; knobs didn't share that gate, so a hand sweeping past one
# while the panel moved could still drag its value.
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
		# The role-identifying name (e.g. "vol", "pan", "lowpass") lives on
		# our parent — this script sits on the "grab" child of analog.tscn.
		var pair := Palette.pair_for_node(get_parent())
		out_color = pair["out"]
		in_color = pair["in"]
	default_shape_size = collision_shape.shape.size
	if has_node("mesh"):
		$mesh.set_surface_override_material(0, RIM.make(out_color, $mesh.mesh))

	# Set rod color if it exists
	if has_node("../rod"):
		get_node("../rod").set_surface_override_material(0, RIM.make(out_color, get_node("../rod").mesh))

	# Use LOCAL position for constraints
	start_local = position.y
	end_local = position.y + height

	# Set initial position based on value
	var y = remap(value, min, max, start_local, end_local)
	position.y = y
	previous_value = value

	create_rod()

func apply_colors() -> void:
	if has_node("mesh"):
		var mat = $mesh.get_surface_override_material(0)
		if mat:
			mat.albedo_color = out_color
	if has_node("../rod"):
		var rod_mat = get_node("../rod").get_surface_override_material(0)
		if rod_mat:
			rod_mat.albedo_color = out_color

func create_rod():
	if has_node("../rod"):
		var rod = get_node("../rod")
		var y = start_local + (height / 2.0)
		rod.position.y = y
		rod.scale.y = height

func set_value(new_value: float):
	# min > max is allowed: that knob runs top to bottom (the category slider).
	value = clampf(new_value, minf(min, max), maxf(min, max))
	if whole:
		value = round(value)
	var y = remap(value, min, max, start_local, end_local)
	position.y = y
	previous_value = value
	update_label()

# Walk up from a finger_tip area to the hand node (the one with a `gesture`
# property). Hand-less tips (e.g. replayed motion circles) drive the slider
# from the tip itself.
func _hand_from_area(area: Area3D) -> Node3D:
	var node: Node = area
	for i in range(5):
		var p = node.get_parent()
		if p == null:
			break
		node = p
		if "gesture" in node:
			return node
	return area

func _on_grab_area_entered(area: Area3D) -> void:
	if not area.is_in_group("finger_tip"):
		return
	PerfLog.mark("knob " + str(get_parent().name if name == "grab" else name))
	if _flip_gate and _flip_gate.is_flipping:
		return

	#collision_shape.shape.size.y = default_shape_size.y * 5
	#collision_shape.shape.size.x = default_shape_size.x * 1.1
	#collision_shape.shape.size.z = default_shape_size.z * 1.1
	#
	# Find hand controller
	hand = _hand_from_area(area)

	# Calculate offset in PARENT'S local space
	var hand_local_y = get_parent().to_local(hand.global_position).y
	grab_offset = position.y - hand_local_y

func _on_grab_area_exited(area: Area3D) -> void:
	if not area.is_in_group("finger_tip"):
		return
	# collision_shape.shape.size = default_shape_size
	hand = null

func _process(delta: float) -> void:
	if _flip_gate and _flip_gate.is_flipping:
		return
	if hand and not is_instance_valid(hand):
		hand = null  # e.g. a replayed circle freed while grabbing
	if hand:
		# Convert hand position to parent's local space
		var hand_local_y = get_parent().to_local(hand.global_position).y
		var new_y = hand_local_y + grab_offset
		position.y = clamp(new_y, start_local, end_local)
	
	# Update value based on LOCAL position
	update_label()
	
	# Only emit signal when value actually changes
	if value != previous_value:
		
		value_changed.emit(value)
		previous_value = value

func update_label():
	value = remap(position.y, start_local, end_local, min, max)
	# A whole-number knob reports exact integers: the position round trip
	# gives 124.9999 for a set 125, which an int assignment truncates to
	# 124 — tempo.gd then re-emitted the wrong BPM to the network on every
	# receive, and two headsets ping-ponged the tempo downwards.
	if whole:
		value = round(value)
	if has_node("label"):
		if get_parent().has_method("format_label"):
			$label.text = get_parent().format_label(value)
		elif whole or label_whole:
			$label.text = str(int(round(value * label_scale)))
		else:
			$label.text = "%.1f" % (value * label_scale)
	# value = float($label.text)

func update_position():
	position.y = remap(value, min, max, start_local, end_local)
