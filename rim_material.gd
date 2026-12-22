extends ShaderMaterial

## The one material every control is made of (rim_light.gdshader). It is
## a ShaderMaterial, but exposes `albedo_color` like the StandardMaterial3D
## it replaced, so the call sites that flash, tween or fade a control's
## colour (`mat.albedo_color = ...`, `albedo_color:a` tweens) did not have
## to change. Make one per control with `make(color)`; the pads' MultiMesh
## takes `make_per_instance()` and keeps colouring through
## set_instance_color. Referenced by preload(), not class_name.

const SHADER := preload("res://rim_light.gdshader")

var albedo_color: Color:
	set(c):
		set_shader_parameter("albedo_color", c)
	get:
		var v = get_shader_parameter("albedo_color")
		return v if v != null else Color.WHITE

## `mesh` is the BoxMesh the material goes on; its size places the edge
## glow. Anything else (or null) gets the Fresnel only.
static func make(color: Color, mesh: Mesh = null):
	var m = load("res://rim_material.gd").new()
	m.shader = SHADER
	m.set_shader_parameter("box_size", _box_size(mesh))
	m.albedo_color = color
	return m

## For a MultiMeshInstance3D: colour comes from each instance's colour.
static func make_per_instance(mesh: Mesh = null):
	var m = load("res://rim_material.gd").new()
	m.shader = SHADER
	m.set_shader_parameter("use_vertex_color", true)
	m.set_shader_parameter("box_size", _box_size(mesh))
	return m

static func _box_size(mesh: Mesh) -> Vector3:
	return (mesh as BoxMesh).size if mesh is BoxMesh else Vector3.ZERO

## True for anything with a colour that can be faded the StandardMaterial3D
## way — the old material or this one.
static func has_albedo(mat: Material) -> bool:
	return mat is StandardMaterial3D or (mat is ShaderMaterial and "albedo_color" in mat)
