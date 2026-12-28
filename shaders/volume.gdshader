// Renders the CA grid by DDA voxel ray marching through the state texture.
// Drawn on the back faces of a unit cube so it also works with the camera inside.
shader_type spatial;
render_mode unshaded, cull_front, blend_mix, depth_draw_always, shadows_disabled, fog_disabled;

uniform sampler3D cells : filter_nearest, repeat_disable;
// Per-voxel afterimage (1 = alive now, fading to 0), drawn as a see-through glow.
uniform sampler3D trails : filter_nearest, repeat_disable;
uniform float trail_strength = 0.0;   // Glow 0..1: how bright and solid trail cubes are
// Trails on: vanished cells linger as fading cubes (presence in the trails texture).
uniform bool trails_on = false;
// 1 texel per 4^3 block of cells: 0 = block is empty, the ray jumps over it.
uniform sampler3D occupancy : filter_nearest, repeat_disable;
uniform bool use_occupancy = false;
uniform float trail_glow = 1.15;
// Trail cells fainter than this are skipped (and left out of the occupancy
// map, so the ray can jump their blocks). Must match TRAIL_MIN in ca_step.glsl.
const float TRAIL_MIN = 0.04;
// A ray whose trail glow is this opaque stops: what lies behind barely shows.
const float TRAIL_OPAQUE = 0.95;
uniform int grid_size = 64;
uniform int states = 5;
uniform bool show_dying = true;
uniform int color_mode = 1;
uniform vec3 color_a : source_color = vec3(1.0, 0.8, 0.25);
uniform vec3 color_b : source_color = vec3(0.55, 0.05, 0.35);
uniform float palette_shift = 0.0;
uniform vec3 light_dir = vec3(0.5, 0.8, 0.3);
uniform float ambient = 0.3;
uniform float ao_strength = 0.85;
uniform bool shadows = true;
uniform float shadow_strength = 0.6;
uniform float edge_strength = 0.3;

varying vec3 v_local;
varying vec3 v_cam;

void vertex() {
	v_local = VERTEX;
	// Per-eye camera position: in multiview (XR) VIEW_MATRIX is the centre
	// view and EYE_OFFSET is this eye's offset in view space (0 on desktop).
	vec3 eye_world = (INV_VIEW_MATRIX * vec4(EYE_OFFSET, 1.0)).xyz;
	v_cam = (inverse(MODEL_MATRIX) * vec4(eye_world, 1.0)).xyz;
}

float cell_state(ivec3 c) {
	if (any(lessThan(c, ivec3(0))) || any(greaterThanEqual(c, ivec3(grid_size)))) {
		return 0.0;
	}
	return texelFetch(cells, c, 0).r;
}

bool solid(ivec3 c) {
	float s = cell_state(c);
	if (show_dying) {
		return s > 0.5;
	}
	return s > 0.5 && s < 1.5;
}

float vox(ivec3 c) {
	return solid(c) ? 1.0 : 0.0;
}

vec3 palette(float x) {
	return 0.5 + 0.5 * cos(6.28318 * (vec3(0.0, 0.33, 0.67) + x));
}

vec3 cell_color(ivec3 c, float s) {
	float n = float(grid_size);
	float d = length(vec3(c) + 0.5 - vec3(n * 0.5)) / (n * 0.5 * 1.7320508);
	if (color_mode == 0) {
		float k = states > 2 ? clamp((s - 1.0) / float(states - 2), 0.0, 1.0) : 0.0;
		return mix(color_a, color_b, k);
	} else if (color_mode == 1) {
		return palette(d * 1.6 + palette_shift);
	} else if (color_mode == 2) {
		return mix(color_a, color_b, clamp(d * 1.8, 0.0, 1.0));
	}
	return (vec3(c) + 0.5) / n;
}

// A see-through cube of alpha a, shaded by the face the ray entered through
// and edged like a solid cube; composited front to back into acc.
void ghost(ivec3 cell, vec3 pos, vec3 dir, float t, vec3 nrm, float a, vec3 col, inout vec4 acc) {
	vec3 fn = dot(nrm, nrm) > 0.5 ? nrm : -dir;
	float shade = 0.55 + 0.45 * max(dot(fn, normalize(light_dir)), 0.0);
	vec3 f = fract(pos + dir * t);
	vec2 uv = abs(fn.x) > 0.5 ? f.yz : (abs(fn.y) > 0.5 ? f.xz : f.xy);
	float e = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
	float edge = 1.0 - edge_strength * (1.0 - smoothstep(0.0, 0.07, e));
	acc.rgb += (1.0 - acc.a) * a * col * shade * edge;
	acc.a += (1.0 - acc.a) * a;
}

bool march(vec3 pos, vec3 dir, ivec3 start, int max_steps, inout vec3 nrm, out float t, out ivec3 hit,
		bool collect, inout vec4 acc) {
	ivec3 cell = start;
	vec3 st = sign(dir);
	vec3 dd = abs(1.0 / dir);
	vec3 side = (st * (vec3(cell) - pos) + st * 0.5 + 0.5) * dd;
	t = 0.0;
	hit = cell;
	for (int i = 0; i < max_steps; i++) {
		if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(grid_size)))) {
			return false;
		}
		if (use_occupancy) {
			ivec3 bc = cell / 4;
			if (texelFetch(occupancy, bc, 0).r < 0.5) {
				// Empty block: jump straight to where the ray leaves it.
				vec3 bnd = vec3(bc * 4) + step(vec3(0.0), dir) * 4.0;
				vec3 tx = (bnd - pos) / dir;
				if (tx.x <= tx.y && tx.x <= tx.z) {
					t = tx.x;
					nrm = vec3(-st.x, 0.0, 0.0);
				} else if (tx.y <= tx.z) {
					t = tx.y;
					nrm = vec3(0.0, -st.y, 0.0);
				} else {
					t = tx.z;
					nrm = vec3(0.0, 0.0, -st.z);
				}
				cell = ivec3(floor(pos + dir * (t + 1e-3)));
				side = (st * (vec3(cell) - pos) + st * 0.5 + 0.5) * dd;
				continue;
			}
		}
		if (solid(cell)) {
			hit = cell;
			return true;
		}
		if (collect) {
			float tr = texelFetch(trails, cell, 0).r;
			if (tr > TRAIL_MIN) {
				// Trail cube: nearly solid when fresh, holding up, fading at the
				// end (1-(1-tr)^2). Glow raises both its opacity and brightness.
				float k = 1.0 - (1.0 - tr) * (1.0 - tr);
				float a = clamp(k * (0.25 + 0.72 * trail_strength), 0.0, 0.97);
				vec3 col = cell_color(cell, 1.0) * (0.5 + trail_glow * trail_strength);
				ghost(cell, pos, dir, t, nrm, a, col, acc);
				if (acc.a >= TRAIL_OPAQUE) {
					return false;   // glow is effectively solid: stop marching
				}
			}
		}
		if (side.x < side.y && side.x < side.z) {
			t = side.x;
			side.x += dd.x;
			cell.x += int(st.x);
			nrm = vec3(-st.x, 0.0, 0.0);
		} else if (side.y < side.z) {
			t = side.y;
			side.y += dd.y;
			cell.y += int(st.y);
			nrm = vec3(0.0, -st.y, 0.0);
		} else {
			t = side.z;
			side.z += dd.z;
			cell.z += int(st.z);
			nrm = vec3(0.0, 0.0, -st.z);
		}
	}
	return false;
}

float corner_ao(float a, float b, float c) {
	if (a + b > 1.5) {
		return 0.0;
	}
	return (3.0 - a - b - c) / 3.0;
}

float face_ao(ivec3 cell, ivec3 n, vec2 uv, ivec3 u, ivec3 v) {
	ivec3 b = cell + n;
	float su0 = vox(b - u);
	float su1 = vox(b + u);
	float sv0 = vox(b - v);
	float sv1 = vox(b + v);
	float a00 = corner_ao(su0, sv0, vox(b - u - v));
	float a10 = corner_ao(su1, sv0, vox(b + u - v));
	float a01 = corner_ao(su0, sv1, vox(b - u + v));
	float a11 = corner_ao(su1, sv1, vox(b + u + v));
	return mix(mix(a00, a10, uv.x), mix(a01, a11, uv.x), uv.y);
}

vec3 fix_dir(vec3 d) {
	if (abs(d.x) < 1e-6) d.x = 1e-6;
	if (abs(d.y) < 1e-6) d.y = 1e-6;
	if (abs(d.z) < 1e-6) d.z = 1e-6;
	return d;
}

void fragment() {
	float N = float(grid_size);
	vec3 ro = v_cam;
	vec3 rd = fix_dir(normalize(v_local - ro));

	// Ray / box [-0.5, 0.5]^3 intersection.
	vec3 inv = 1.0 / rd;
	vec3 t0 = (vec3(-0.5) - ro) * inv;
	vec3 t1 = (vec3(0.5) - ro) * inv;
	vec3 tmin = min(t0, t1);
	vec3 tmax = max(t0, t1);
	float tn = max(max(tmin.x, tmin.y), tmin.z);
	float tf = min(min(tmax.x, tmax.y), tmax.z);
	if (tf <= max(tn, 0.0)) {
		discard;
	}
	vec3 nrm = vec3(0.0);
	if (tn > 0.0) {
		if (tmin.x >= tmin.y && tmin.x >= tmin.z) {
			nrm = vec3(-sign(rd.x), 0.0, 0.0);
		} else if (tmin.y >= tmin.z) {
			nrm = vec3(0.0, -sign(rd.y), 0.0);
		} else {
			nrm = vec3(0.0, 0.0, -sign(rd.z));
		}
	}
	vec3 gpos = (ro + rd * max(tn, 0.0) + 0.5) * N;
	ivec3 start = clamp(ivec3(floor(gpos)), ivec3(0), ivec3(grid_size - 1));
	float t;
	ivec3 hit;
	vec4 acc = vec4(0.0);
	bool got = march(gpos, rd, start, grid_size * 3, nrm, t, hit, trails_on, acc);
	if (!got) {
		// Only trail glow along this ray (or nothing).
		if (acc.a < 0.004) {
			discard;
		}
		vec4 wclip = PROJECTION_MATRIX * VIEW_MATRIX * (MODEL_MATRIX * vec4(gpos / N - 0.5, 1.0));
		DEPTH = wclip.z / wclip.w;
		ALBEDO = acc.rgb / acc.a;
		ALPHA = acc.a;
	} else {
		if (dot(nrm, nrm) < 0.5) {
			nrm = -rd;
		}
		vec3 hp = gpos + rd * t;

		// In-face coordinates for AO and edge lines.
		ivec3 n = ivec3(round(nrm));
		vec3 f = clamp(hp - vec3(hit), 0.0, 1.0);
		ivec3 u;
		ivec3 v;
		vec2 uv;
		if (n.x != 0) {
			u = ivec3(0, 1, 0); v = ivec3(0, 0, 1); uv = f.yz;
		} else if (n.y != 0) {
			u = ivec3(1, 0, 0); v = ivec3(0, 0, 1); uv = f.xz;
		} else {
			u = ivec3(1, 0, 0); v = ivec3(0, 1, 0); uv = f.xy;
		}
		float ao = mix(1.0, 0.25 + 0.75 * face_ao(hit, n, uv, u, v), ao_strength);

		vec3 L = fix_dir(normalize(light_dir));
		float diff = max(dot(nrm, L), 0.0);
		float sh = 1.0;
		if (shadows && diff > 0.0) {
			vec3 sp = hp + nrm * 0.01;
			vec3 dn = vec3(0.0);
			float st2;
			ivec3 shit;
			vec4 unused = vec4(0.0);
			if (march(sp, L, ivec3(floor(sp)), grid_size * 2, dn, st2, shit, false, unused)) {
				sh = 1.0 - shadow_strength;
			}
		}
		float e = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
		float edge = 1.0 - edge_strength * (1.0 - smoothstep(0.0, 0.07, e));

		vec3 base = cell_color(hit, cell_state(hit));
		float hemi = ambient * (0.75 + 0.25 * nrm.y);
		vec3 col = base * (hemi * ao + diff * sh * (1.0 - ambient) * 1.1 * (0.5 + 0.5 * ao)) * edge;

		vec3 local_hit = hp / N - 0.5;
		vec4 world = MODEL_MATRIX * vec4(local_hit, 1.0);
		vec4 clip = PROJECTION_MATRIX * VIEW_MATRIX * world;
		DEPTH = clip.z / clip.w;
		ALBEDO = acc.rgb + (1.0 - acc.a) * col;
		ALPHA = 1.0;
	}
}
