class_name CAGpu
extends RefCounted
## Runs a 3D cellular automaton entirely on the GPU using a compute shader on the
## main RenderingDevice. State lives in two ping-ponged 3D textures that the
## volume shader samples directly — no CPU readback.

const SHADER_PATH := "res://shaders/ca_step.glsl"

var rd: RenderingDevice
var shader: RID
var pipeline: RID
var size := 0
var generation := 0

var _tex: Array[RID] = [RID(), RID()]
var _sets: Array[RID] = [RID(), RID()]   # _sets[i] reads _tex[i], writes _tex[1 - i]
var _textures: Array[Texture3DRD] = []
var _trail := RID()
var _trail_texture: Texture3DRD
const BRICK := 4
var _occ := RID()
var _occ_texture: Texture3DRD
var _cur := 0

# Statistics for the sound engine (see ca_step.glsl binding 4), read back
# without stalling: one asynchronous read in flight at a time.
var _stats_buf := RID()
var _stats_pending := false
var _stats_steps := 0           # generations since the counters were last read
var _stats_since := 0           # usec when they were last read
## Latest statistics: alive / dying cells, births / deaths per second and per
## generation, centroid of the live cells (0..1 in each axis).
var stats := {"alive": 0, "dying": 0, "births_per_s": 0.0, "deaths_per_s": 0.0,
	"births_per_gen": 0.0, "centroid": Vector3(0.5, 0.5, 0.5)}

# Rule & seed parameters, read at every dispatch so they can change live.
var survive_mask := 0
var birth_mask := 0
var states := 5
var neighborhood := 0  # 0 Moore, 1 von Neumann
var wrap := true
var seed_shape := 0
var seed_radius := 6.0
var density := 0.35


func _init() -> void:
	rd = RenderingServer.get_rendering_device()
	if rd == null:
		push_error("No RenderingDevice: use the Forward+ or Mobile renderer.")
		return
	var file: RDShaderFile = load(SHADER_PATH)
	shader = rd.shader_create_from_spirv(file.get_spirv())
	pipeline = rd.compute_pipeline_create(shader)


func is_valid() -> bool:
	return rd != null and pipeline.is_valid()


func allocate(n: int) -> void:
	_free_grid()
	size = n
	var fmt := RDTextureFormat.new()
	fmt.format = RenderingDevice.DATA_FORMAT_R32_SFLOAT
	fmt.texture_type = RenderingDevice.TEXTURE_TYPE_3D
	fmt.width = n
	fmt.height = n
	fmt.depth = n
	fmt.usage_bits = (RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		| RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT)
	for i in 2:
		_tex[i] = rd.texture_create(fmt, RDTextureView.new(), [])
		rd.texture_clear(_tex[i], Color(0, 0, 0, 0), 0, 1, 0, 1)
	_trail = rd.texture_create(fmt, RDTextureView.new(), [])
	rd.texture_clear(_trail, Color(0, 0, 0, 0), 0, 1, 0, 1)
	_trail_texture = Texture3DRD.new()
	_trail_texture.texture_rd_rid = _trail
	var ofmt := RDTextureFormat.new()
	ofmt.format = RenderingDevice.DATA_FORMAT_R32_SFLOAT
	ofmt.texture_type = RenderingDevice.TEXTURE_TYPE_3D
	var bs := ceili(float(n) / BRICK)
	ofmt.width = bs
	ofmt.height = bs
	ofmt.depth = bs
	ofmt.usage_bits = fmt.usage_bits
	_occ = rd.texture_create(ofmt, RDTextureView.new(), [])
	rd.texture_clear(_occ, Color(1, 1, 1, 1), 0, 1, 0, 1)
	_occ_texture = Texture3DRD.new()
	_occ_texture.texture_rd_rid = _occ
	_stats_buf = rd.storage_buffer_create(32)
	rd.buffer_clear(_stats_buf, 0, 32)
	_stats_pending = false
	_stats_steps = 0
	_stats_since = Time.get_ticks_usec()
	for i in 2:
		var a := RDUniform.new()
		a.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		a.binding = 0
		a.add_id(_tex[i])
		var b := RDUniform.new()
		b.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		b.binding = 1
		b.add_id(_tex[1 - i])
		var c := RDUniform.new()
		c.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		c.binding = 2
		c.add_id(_trail)
		var d := RDUniform.new()
		d.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		d.binding = 3
		d.add_id(_occ)
		var e := RDUniform.new()
		e.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		e.binding = 4
		e.add_id(_stats_buf)
		_sets[i] = rd.uniform_set_create([a, b, c, d, e], shader, 0)
	_textures.clear()
	for i in 2:
		var t := Texture3DRD.new()
		t.texture_rd_rid = _tex[i]
		_textures.append(t)
	_cur = 0
	generation = 0


func current_texture() -> Texture3DRD:
	return _textures[_cur] if _textures.size() == 2 else null


func trail_texture() -> Texture3DRD:
	return _trail_texture


## Updates per-voxel presence: visible cells rise by `rise` (frame time /
## fade-in time), vanished ones fall by `decay` (frame time / persist time).
## `dying_visible`: dying cells count as visible. Call once a frame.
func update_trails(decay: float, rise := 1.0, dying_visible := true) -> void:
	_dispatch(3, 1 if dying_visible else 0, decay, rise)


func occupancy_texture() -> Texture3DRD:
	return _occ_texture


## Rebuilds the empty-space map for the current generation + trails. Call
## once a frame after stepping/trails, before drawing.
func update_occupancy() -> void:
	if size == 0:
		return
	rd.buffer_clear(_stats_buf, 8, 24)   # per-frame counts; births/deaths keep accumulating
	_dispatch(4)
	_request_stats()


## Starts an asynchronous read of the counters (if none is in flight) and
## restarts the birth/death accumulation; `stats` updates when it lands.
func _request_stats() -> void:
	if _stats_pending:
		return
	var now := Time.get_ticks_usec()
	var secs := maxf((now - _stats_since) / 1e6, 1e-3)
	var steps := _stats_steps
	var n := size
	_stats_pending = true
	var err := rd.buffer_get_data_async(_stats_buf, func(data: PackedByteArray) -> void:
		_stats_pending = false
		if data.size() < 28 or n != size:
			return
		var alive := data.decode_u32(8)
		var born := data.decode_u32(0)
		var died := data.decode_u32(4)
		stats.alive = alive
		stats.dying = data.decode_u32(12)
		# Smoothed over ~0.4 s: at low speeds most frames have no new generation.
		var k := 1.0 - exp(-secs / 0.4)
		stats.births_per_s = lerpf(stats.births_per_s, born / secs, k)
		stats.deaths_per_s = lerpf(stats.deaths_per_s, died / secs, k)
		if steps > 0:
			stats.births_per_gen = float(born) / steps
		if alive > 0:
			stats.centroid = Vector3(data.decode_u32(16), data.decode_u32(20), data.decode_u32(24)) / (float(alive) * n))
	if err != OK:
		_stats_pending = false
		return
	rd.buffer_clear(_stats_buf, 0, 8)
	_stats_steps = 0
	_stats_since = now


func clear_trails() -> void:
	if _trail.is_valid():
		rd.texture_clear(_trail, Color(0, 0, 0, 0), 0, 1, 0, 1)


func step(count := 1) -> void:
	for i in count:
		_dispatch(0)
		generation += 1
		_stats_steps += 1


func reseed() -> void:
	_dispatch(1, randi())
	generation = 0
	clear_trails()


func add_noise() -> void:
	_dispatch(2, randi())


func _dispatch(mode: int, rng_seed := 0, decay := 1.0, rise := -1.0) -> void:
	if size == 0:
		return
	var pc := PackedByteArray()
	pc.resize(96)
	pc.encode_s32(0, size)
	pc.encode_u32(4, survive_mask)
	pc.encode_u32(8, birth_mask)
	pc.encode_s32(12, states)
	pc.encode_s32(16, neighborhood)
	pc.encode_s32(20, 1 if wrap else 0)
	pc.encode_s32(24, mode)
	pc.encode_s32(28, seed_shape)
	pc.encode_float(32, seed_radius)
	pc.encode_float(36, rise if rise >= 0.0 else density)
	pc.encode_u32(40, rng_seed & 0xFFFFFFFF)
	pc.encode_float(44, decay)
	var groups := ceili(size / 8.0)
	if mode == 4:
		groups = ceili(ceili(float(size) / BRICK) / 8.0)
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, pipeline)
	rd.compute_list_bind_uniform_set(cl, _sets[_cur], 0)
	rd.compute_list_set_push_constant(cl, pc, pc.size())
	rd.compute_list_dispatch(cl, groups, groups, groups)
	rd.compute_list_end()
	if mode < 3:   # trail / occupancy passes don't produce a new generation
		_cur = 1 - _cur


## Writes `value` (1 = alive, 0 = empty) into every cell within `radius`
## cells of the segment a..b (cell coordinates), in the current generation.
func paint(a: Vector3, b: Vector3, radius: float, value: float) -> void:
	if size == 0:
		return
	var lo := Vector3i((a.min(b) - Vector3.ONE * radius).floor()).clamp(Vector3i.ZERO, Vector3i.ONE * (size - 1))
	var hi := Vector3i((a.max(b) + Vector3.ONE * radius).ceil()).clamp(Vector3i.ZERO, Vector3i.ONE * (size - 1))
	var ext := hi - lo + Vector3i.ONE
	var pc := PackedByteArray()
	pc.resize(96)
	pc.encode_s32(0, size)
	pc.encode_s32(24, 5)
	for i in 3:
		pc.encode_float(48 + i * 4, a[i])
		pc.encode_float(64 + i * 4, b[i])
		pc.encode_s32(80 + i * 4, lo[i])
	pc.encode_float(60, radius)
	pc.encode_float(76, value)
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, pipeline)
	rd.compute_list_bind_uniform_set(cl, _sets[1 - _cur], 0)   # its write image is the current generation
	rd.compute_list_set_push_constant(cl, pc, pc.size())
	rd.compute_list_dispatch(cl, ceili(ext.x / 8.0), ceili(ext.y / 8.0), ceili(ext.z / 8.0))
	rd.compute_list_end()


func _free_grid() -> void:
	for t in _textures:
		t.texture_rd_rid = RID()
	_textures.clear()
	if _trail_texture:
		_trail_texture.texture_rd_rid = RID()
	if _occ_texture:
		_occ_texture.texture_rd_rid = RID()
	for i in 2:
		if _sets[i].is_valid() and rd.uniform_set_is_valid(_sets[i]):
			rd.free_rid(_sets[i])
		_sets[i] = RID()
		if _tex[i].is_valid():
			rd.free_rid(_tex[i])
		_tex[i] = RID()
	if _trail.is_valid():
		rd.free_rid(_trail)
	_trail = RID()
	if _occ.is_valid():
		rd.free_rid(_occ)
	_occ = RID()
	if _stats_buf.is_valid():
		rd.free_rid(_stats_buf)
	_stats_buf = RID()


func free_all() -> void:
	if rd == null:
		return
	_free_grid()
	if pipeline.is_valid():
		rd.free_rid(pipeline)
	if shader.is_valid():
		rd.free_rid(shader)
