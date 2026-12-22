// Shared look for every control (buttons, knobs, pads, minimize cubes):
// the flat palette colour, a little brighter (same hue) along the edges
// of the box and on faces seen at a glancing angle (Fresnel), with a
// little extra opacity there, so the controls read as lit glass instead
// of flat tinted boxes. The edge is found from the vertex's position in the mesh's own
// space against `box_size` (every control mesh is a BoxMesh; the wrapper
// fills the size in), so it is a fixed real-world width on every face —
// an earlier UV-based version assumed a face atlas the BoxMesh doesn't
// have and drew stripes across the faces. Unshaded, no textures.
shader_type spatial;
render_mode unshaded, blend_mix, cull_back;

uniform vec4 albedo_color : source_color = vec4(1.0);
uniform bool use_vertex_color = false;   // MultiMesh pads: colour per instance
uniform vec3 box_size = vec3(0.0);       // mesh size in local units; 0 = no edge glow
uniform float edge_width : hint_range(0.0, 0.05) = 0.002;  // metres, world scale
uniform float edge_strength : hint_range(0.0, 1.0) = 0.45;
uniform float rim_power : hint_range(0.5, 8.0) = 8.0;
uniform float rim_strength : hint_range(0.0, 1.0) = 0.3;
uniform float glow_alpha : hint_range(0.0, 1.0) = 0.3;   // extra opacity in the glow, relative to the base alpha
uniform float lift : hint_range(0.0, 2.0) = 0.8;         // how much brighter the glow is than the base, same hue

varying vec4 v_color;
varying vec3 v_local;  // vertex position in the box's own frame, world-scaled
varying vec3 v_half;   // the box's half extents, world-scaled

void vertex() {
	v_color = COLOR;
	// Per-axis scale of this instance (node scale, or the MultiMesh
	// instance transform — the pads are a unit box scaled per pad), so
	// edge_width means the same metres on every control.
	vec3 sc = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	v_local = VERTEX * sc;
	v_half = box_size * 0.5 * sc;
}

void fragment() {
	vec4 base = use_vertex_color ? v_color : albedo_color;
	float edge = 0.0;
	if (box_size.x > 0.0) {
		// Distance to the box surface along each axis; on a face one of
		// these is ~0 (the face's own axis). The distance to the nearest
		// edge of that face is the smaller of the other two.
		vec3 d = v_half - abs(v_local);
		float lo = min(d.x, min(d.y, d.z));
		float hi = max(d.x, max(d.y, d.z));
		float mid = d.x + d.y + d.z - lo - hi;
		// Thin pieces (knob rods, a cube mid-shrink) get a proportionally
		// thinner edge instead of glowing all over.
		float w = min(edge_width, min(v_half.x, min(v_half.y, v_half.z)) * 0.5);
		edge = (1.0 - smoothstep(0.0, w, mid)) * edge_strength;
	}
	float rim = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), rim_power) * rim_strength;
	float glow = clamp(max(edge, rim), 0.0, 1.0);
	// The glow is the control's own colour, brighter — not white — and it
	// scales with the base alpha, so a control faded to nothing stays
	// invisible, edges included.
	ALBEDO = base.rgb * (1.0 + glow * lift);
	ALPHA = clamp(base.a * (1.0 + glow * glow_alpha), 0.0, 1.0);
}
