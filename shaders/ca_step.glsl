#[compute]
#version 450

// One generation of a 3D "Generations" cellular automaton.
// State 0 = dead, 1 = alive (firing), 2..states-1 = dying (refractory, fading out).
// Only cells in state 1 count as neighbours.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 8) in;

layout(set = 0, binding = 0, r32f) uniform readonly image3D src_img;
layout(set = 0, binding = 1, r32f) uniform writeonly image3D dst_img;
// Per-voxel afterimage: 1 where a cell is alive, then fades (mode 3).
layout(set = 0, binding = 2, r32f) uniform image3D trail_img;
// One texel per BRICK^3 block: 1 if anything in it is visible (mode 4).
// The renderer's ray march skips empty blocks in a single step.
layout(set = 0, binding = 3, r32f) uniform writeonly image3D occ_img;
#define BRICK 4
// Trails fainter than this don't draw (TRAIL_MIN in volume.gdshader), so
// they don't keep a block occupied either.
#define TRAIL_MIN 0.04
// Simulation statistics for the sound engine, read back asynchronously:
// [0] births, [1] deaths (accumulated over steps until the CPU reads them),
// [2] alive, [3] dying, [4..6] sum of alive cell x/y/z (rewritten every frame by mode 4).
layout(set = 0, binding = 4, std430) buffer Stats { uint v[8]; } stats;
shared uint s_born;
shared uint s_died;

layout(push_constant, std430) uniform Params {
	int size;
	uint survive_mask;   // bit n set => alive cell with n neighbours survives
	uint birth_mask;     // bit n set => dead cell with n neighbours is born
	int states;
	int neighborhood;    // 0 = Moore (26), 1 = von Neumann (6)
	int wrap;            // 1 = toroidal edges
	int mode;            // 0 = step, 1 = seed, 2 = add noise, 3 = update trails, 4 = occupancy, 5 = paint
	int seed_shape;      // 0 = cube, 1 = sphere, 2 = full grid, 3 = single cell
	float seed_radius;
	float density;
	uint seed;
	float decay;         // mode 3: amount the trail fades this frame (frame time / persist time); density = fade-in rise
	vec4 brush_a;        // mode 5: capsule start (cell coords) + radius (cells)
	vec4 brush_b;        // mode 5: capsule end + value to write (1 = alive, 0 = erase)
	ivec4 box_min;       // mode 5: grid offset of the dispatch box around the capsule
} p;

uint pcg(uint v) {
	uint state = v * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return (word >> 22u) ^ word;
}

float rand3(ivec3 c) {
	uint h = pcg(uint(c.x) ^ pcg(uint(c.y) ^ pcg(uint(c.z) ^ pcg(p.seed))));
	return float(h) * (1.0 / 4294967296.0);
}

int firing(ivec3 c) {
	if (p.wrap != 0) {
		c = (c + ivec3(p.size)) % ivec3(p.size);
	} else if (any(lessThan(c, ivec3(0))) || any(greaterThanEqual(c, ivec3(p.size)))) {
		return 0;
	}
	float s = imageLoad(src_img, c).r;
	return (s > 0.5 && s < 1.5) ? 1 : 0;
}

bool in_seed_region(ivec3 id) {
	vec3 d = vec3(id - ivec3(p.size / 2));
	if (p.seed_shape == 0) return all(lessThanEqual(abs(d), vec3(p.seed_radius)));
	if (p.seed_shape == 1) return length(d) <= p.seed_radius;
	if (p.seed_shape == 2) return true;
	return all(equal(id, ivec3(p.size / 2)));
}

void step_cell(ivec3 id) {
	int st = int(imageLoad(src_img, id).r + 0.5);
	int n = 0;
	if (p.neighborhood == 0) {
		for (int z = -1; z <= 1; z++)
		for (int y = -1; y <= 1; y++)
		for (int x = -1; x <= 1; x++) {
			if (x == 0 && y == 0 && z == 0) continue;
			n += firing(id + ivec3(x, y, z));
		}
	} else {
		n += firing(id + ivec3(1, 0, 0));
		n += firing(id + ivec3(-1, 0, 0));
		n += firing(id + ivec3(0, 1, 0));
		n += firing(id + ivec3(0, -1, 0));
		n += firing(id + ivec3(0, 0, 1));
		n += firing(id + ivec3(0, 0, -1));
	}

	int ns;
	if (st == 0) {
		ns = ((p.birth_mask >> uint(n)) & 1u) != 0u ? 1 : 0;
	} else if (st == 1) {
		ns = ((p.survive_mask >> uint(n)) & 1u) != 0u ? 1 : (p.states > 2 ? 2 : 0);
	} else {
		ns = st + 1;
		if (ns >= p.states) ns = 0;
	}
	if (st == 0 && ns == 1) atomicAdd(s_born, 1u);
	else if (st == 1 && ns != 1) atomicAdd(s_died, 1u);
	imageStore(dst_img, id, vec4(float(ns)));
}

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);

	if (p.mode == 5) {
		// Paint: the bound set writes the current generation in place.
		ivec3 c = id + p.box_min.xyz;
		if (any(greaterThanEqual(c, ivec3(p.size)))) return;
		vec3 pt = vec3(c) + 0.5;
		vec3 ab = p.brush_b.xyz - p.brush_a.xyz;
		float h = clamp(dot(pt - p.brush_a.xyz, ab) / max(dot(ab, ab), 1e-6), 0.0, 1.0);
		if (length(pt - p.brush_a.xyz - ab * h) > p.brush_a.w) return;
		float v = p.brush_b.w;
		imageStore(dst_img, c, vec4(v));
		imageStore(trail_img, c, vec4(v > 0.5 ? 1.0 : 0.0));
		return;
	}

	if (p.mode == 4) {
		int bs = (p.size + BRICK - 1) / BRICK;
		if (any(greaterThanEqual(id, ivec3(bs)))) return;
		float occ = 0.0;
		uint alive = 0u, dying = 0u;
		uvec3 sum = uvec3(0u);
		for (int z = 0; z < BRICK; z++)
		for (int y = 0; y < BRICK; y++)
		for (int x = 0; x < BRICK; x++) {
			ivec3 c = id * BRICK + ivec3(x, y, z);
			if (any(greaterThanEqual(c, ivec3(p.size)))) continue;
			float s = imageLoad(src_img, c).r;
			if (s > 0.5) {
				occ = 1.0;
				if (s < 1.5) {
					alive++;
					sum += uvec3(c);
				} else {
					dying++;
				}
			} else if (occ == 0.0 && imageLoad(trail_img, c).r > TRAIL_MIN) {
				occ = 1.0;
			}
		}
		imageStore(occ_img, id, vec4(occ));
		if (alive > 0u) {
			atomicAdd(stats.v[2], alive);
			atomicAdd(stats.v[4], sum.x);
			atomicAdd(stats.v[5], sum.y);
			atomicAdd(stats.v[6], sum.z);
		}
		if (dying > 0u) atomicAdd(stats.v[3], dying);
		return;
	}

	bool inside = all(lessThan(id, ivec3(p.size)));

	if (p.mode == 0) {
		if (gl_LocalInvocationIndex == 0u) {
			s_born = 0u;
			s_died = 0u;
		}
		barrier();
		if (inside) step_cell(id);
		barrier();
		if (gl_LocalInvocationIndex == 0u) {
			if (s_born > 0u) atomicAdd(stats.v[0], s_born);
			if (s_died > 0u) atomicAdd(stats.v[1], s_died);
		}
		return;
	}

	if (!inside) return;

	if (p.mode == 3) {
		// Presence: rises by `density` a frame while the cell is visible (fade-in),
		// falls by `decay` once it is gone (trail). `seed` != 0: dying cells
		// count as visible, so the trail starts at full when they vanish.
		float s = imageLoad(src_img, id).r;
		bool vis = p.seed != 0u ? s > 0.5 : (s > 0.5 && s < 1.5);
		float t = imageLoad(trail_img, id).r;
		t = vis ? min(t + p.density, 1.0) : max(t - p.decay, 0.0);
		imageStore(trail_img, id, vec4(t));
		return;
	}

	if (p.mode == 1 || p.mode == 2) {
		bool on = in_seed_region(id) && (p.seed_shape == 3 || rand3(id) < p.density);
		float v = on ? 1.0 : 0.0;
		if (p.mode == 2 && !on) v = imageLoad(src_img, id).r; // add noise on top of current
		imageStore(dst_img, id, vec4(v));
		return;
	}
}
