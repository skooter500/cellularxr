class_name OrbitCamera
extends Camera3D
## Left/right drag to orbit, wheel to zoom, middle drag to pan.

var yaw := 0.7
var pitch := 0.45
var distance := 19.0
var target := Vector3.ZERO
var auto_rotate := true
var auto_speed := 0.15

var _rotating := false
var _panning := false


func _ready() -> void:
	fov = 50.0
	_update()


## Input is forwarded from main.gd because the camera lives in a SubViewport.
func handle_release(event: InputEvent) -> void:
	# Catch releases even when they happen over the UI.
	if event is InputEventMouseButton and not event.pressed:
		_rotating = false
		_panning = false


func handle_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT:
				_rotating = event.pressed
			MOUSE_BUTTON_MIDDLE:
				_panning = event.pressed
			MOUSE_BUTTON_WHEEL_UP:
				distance = maxf(distance * 0.9, 1.0)
			MOUSE_BUTTON_WHEEL_DOWN:
				distance = minf(distance * 1.1, 100.0)
	elif event is InputEventMouseMotion:
		if _rotating:
			yaw -= event.relative.x * 0.006
			pitch = clampf(pitch + event.relative.y * 0.006, -1.55, 1.55)
		elif _panning:
			var s := distance * 0.0015
			target += (-global_basis.x * event.relative.x + global_basis.y * event.relative.y) * s


func _process(delta: float) -> void:
	if auto_rotate and not _rotating:
		yaw += auto_speed * delta
	_update()


func _update() -> void:
	var off := Vector3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw)) * distance
	global_position = target + off
	look_at(target, Vector3.UP)
