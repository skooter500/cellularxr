class_name ReplayTip

extends BoneAttachment3D

# Set by motion_recorder during playback so pads/sliders see replayed pinches.
var gesture: String = ""

# Call after adding to the tree: tint the sphere (per-instance material) and
# set the L/R label.
func setup(color: Color, label_text: String) -> void:
	var mat = StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	$right_hand/MeshInstance3D.set_surface_override_material(0, mat)
	$right_hand/mode.text = label_text
