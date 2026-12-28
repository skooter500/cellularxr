class_name CAAudio
extends AudioStreamPlayer3D
## Ambient generative sound for the cellular automaton, synthesised sample by
## sample into an AudioStreamGenerator and played from the cube's position.
##
## What drives what:
##   rule (survive/birth masks) -> key and chord (major/minor), so each rule has its own drone
##   neighbourhood              -> drone timbre: von Neumann = pure sines, Moore = reedy
##   states                     -> spread of the drone chord (more states = wider, richer)
##   live cells                 -> drone loudness
##   births per second          -> filter brightness and the rate of high "sparkle" notes
##   deaths per second          -> lower, softer bell notes
##   dying cells                -> breathy filtered noise
##   centroid of live cells     -> x: stereo position of the notes, y: their octave
##   speed (gen/s)              -> tremolo rate
##   persistence (trail secs)   -> note ring time, echo feedback, reverb size and mix
##
## Output goes through its own bus with a light stereo delay and a reverb.
##   paused                     -> notes stop, the drone keeps breathing

const RATE := 22050.0
const PENTA := [0, 2, 4, 7, 9, 12, 14, 16]
const MAX_GRAINS := 12
const DELAY_SECS := 0.43

## Master level 0..1 and mute.
var level := 0.7:
	set(v):
		level = v
		_apply_volume()
var muted := false:
	set(v):
		muted = v
		_apply_volume()
## 0..1 multiplier on top of level, for fading the sound in and out (lobby).
var fade := 1.0:
	set(v):
		fade = v
		_apply_volume()

# Inputs, set each frame by update_from().
var _alive_amt := 0.0
var _dying_amt := 0.0
var _activity := 0.0
var _birth_rate := 0.0
var _death_rate := 0.0
var _centroid := Vector3(0.5, 0.5, 0.5)
var _running := true
var _speed := 15.0
var _persist := 0.0
var _root := 55.0
var _chord: Array[float] = [0.0, 7.0, 12.0, 16.0]
var _moore := true

var _pb: AudioStreamGeneratorPlayback
var _reverb: AudioEffectReverb
var _ph := PackedFloat64Array([0, 0, 0, 0])
var _amp := 0.0
var _cut := 400.0
var _noise_amp := 0.0
var _lfo := 0.0
var _lp1 := 0.0
var _lp2 := 0.0
var _nlp := 0.0
var _birth_acc := 0.0
var _death_acc := 0.0
# Grains: phase, phase step, amplitude, decay per sample, pan (-1..1)
var _g_ph := PackedFloat32Array()
var _g_step := PackedFloat32Array()
var _g_amp := PackedFloat32Array()
var _g_dec := PackedFloat32Array()
var _g_pan := PackedFloat32Array()
var _dl := PackedFloat32Array()
var _dr := PackedFloat32Array()
var _di := 0


func _ready() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = RATE
	gen.buffer_length = 0.2
	stream = gen
	for arr in [_g_ph, _g_step, _g_amp, _g_dec, _g_pan]:
		arr.resize(MAX_GRAINS)
		arr.fill(0.0)
	_dl.resize(int(DELAY_SECS * RATE))
	_dl.fill(0.0)
	_dr.resize(int(DELAY_SECS * RATE * 1.13))
	_dr.fill(0.0)
	bus = _make_fx_bus()
	_apply_volume()
	play()
	_pb = get_stream_playback()


## An "Automaton" bus with a light stereo delay and a reverb, created once.
## Persist also deepens the reverb (see update_from).
func _make_fx_bus() -> StringName:
	var name := &"Automaton"
	var idx := AudioServer.get_bus_index(name)
	if idx >= 0:
		return name
	idx = AudioServer.bus_count
	AudioServer.add_bus(idx)
	AudioServer.set_bus_name(idx, name)
	AudioServer.set_bus_send(idx, &"Master")
	var dly := AudioEffectDelay.new()
	dly.dry = 1.0
	dly.tap1_active = true
	dly.tap1_delay_ms = 280.0
	dly.tap1_level_db = -10.0
	dly.tap1_pan = -0.5
	dly.tap2_active = true
	dly.tap2_delay_ms = 560.0
	dly.tap2_level_db = -14.0
	dly.tap2_pan = 0.5
	dly.feedback_active = true
	dly.feedback_delay_ms = 840.0
	dly.feedback_level_db = -16.0
	dly.feedback_lowpass = 3000.0
	AudioServer.add_bus_effect(idx, dly)
	_reverb = AudioEffectReverb.new()
	_reverb.room_size = 0.7
	_reverb.damping = 0.4
	_reverb.spread = 1.0
	_reverb.hipass = 0.1
	_reverb.predelay_msec = 30.0
	_reverb.dry = 1.0
	_reverb.wet = 0.3
	AudioServer.add_bus_effect(idx, _reverb)
	return name


func _apply_volume() -> void:
	var v := level * fade
	volume_db = -80.0 if muted or v <= 0.001 else linear_to_db(v)


## Reads the simulation's rule and latest statistics.
func update_from(sim: CAGpu, speed: float, persist: float, running: bool) -> void:
	var cells := float(maxi(sim.size, 1)) ** 3
	var st: Dictionary = sim.stats
	_alive_amt = clampf(sqrt(st.alive / cells) * 3.0, 0.0, 1.0)
	_dying_amt = clampf(sqrt(st.dying / cells) * 2.0, 0.0, 1.0)
	_activity = clampf(sqrt(st.births_per_s / cells * 20.0), 0.0, 1.0)
	_birth_rate = clampf(log(1.0 + st.births_per_s) * 1.6, 0.0, 22.0) if running else 0.0
	_death_rate = clampf(log(1.0 + st.deaths_per_s) * 0.6, 0.0, 8.0) if running else 0.0
	_centroid = st.centroid
	_running = running
	_speed = speed
	_persist = persist
	_moore = sim.neighborhood == 0
	if _reverb:
		_reverb.room_size = clampf(0.6 + persist * 0.07, 0.0, 0.95)
		_reverb.wet = clampf(0.25 + persist * 0.04, 0.0, 0.5)
	# Key from the rule: same rule, same drone.
	var key := (sim.birth_mask * 7 + sim.survive_mask * 3) % 12
	_root = 55.0 * pow(2.0, key / 12.0)
	var minor := _popcount(sim.survive_mask) % 2 == 0
	var spread := clampf((sim.states - 2) / 12.0, 0.0, 1.0)
	_chord = [0.0, 7.0, 12.0, (15.0 if minor else 16.0) + (7.0 if spread > 0.5 else 0.0)]


func _popcount(m: int) -> int:
	var c := 0
	while m:
		c += m & 1
		m >>= 1
	return c


func _spawn(freq: float, amp: float, ring: float, pan: float) -> void:
	var best := 0
	for i in MAX_GRAINS:   # take a silent slot, else the quietest
		if _g_amp[i] < _g_amp[best]:
			best = i
	_g_ph[best] = 0.0
	_g_step[best] = TAU * freq / RATE
	_g_amp[best] = amp
	_g_dec[best] = exp(-1.0 / (ring * RATE))
	_g_pan[best] = clampf(pan, -1.0, 1.0)


func _process(delta: float) -> void:
	if _pb == null:
		return
	var n := _pb.get_frames_available()
	if n <= 0:
		return
	var block := n / RATE

	# Notes for this block: births sparkle high, deaths ring low.
	_birth_acc += _birth_rate * block
	while _birth_acc >= 1.0:
		_birth_acc -= 1.0
		var oct := 2.0 + floorf(_centroid.y * 2.0 + randf() * 0.8)
		var f := _root * pow(2.0, oct + PENTA[randi() % PENTA.size()] / 12.0)
		_spawn(f, 0.09 + 0.07 * _activity, 0.12 + _persist * 0.25, (_centroid.x - 0.5) * 2.0 + randf_range(-0.4, 0.4))
	_death_acc += _death_rate * block
	while _death_acc >= 1.0:
		_death_acc -= 1.0
		var f2 := _root * pow(2.0, 1.0 + PENTA[randi() % 5] / 12.0)
		_spawn(f2, 0.07, 0.5 + _persist * 0.4, randf_range(-0.7, 0.7))

	# Block-rate targets, ramped linearly across the block to avoid zipper noise.
	var amp_t := 0.14 + 0.3 * _alive_amt
	var cut_t := 180.0 + 2600.0 * _activity * (0.6 + 0.8 * _centroid.y)
	var noise_t := 0.12 * _dying_amt
	var amp0 := _amp
	var amp_step := (amp_t - _amp) * minf(1.0, block * 3.0) / n
	_cut = lerpf(_cut, cut_t, minf(1.0, block * 4.0))
	_noise_amp = lerpf(_noise_amp, noise_t, minf(1.0, block * 3.0))
	var g := 1.0 - exp(-TAU * _cut / RATE)
	var ng := 1.0 - exp(-TAU * (_cut * 0.7 + 300.0) / RATE)
	var lfo_step := TAU * (0.05 + _speed * 0.04) / RATE
	var fb := clampf(0.25 + 0.12 * _persist, 0.0, 0.8)
	var steps := PackedFloat64Array()
	steps.resize(4)
	for v in 4:
		var det := 1.0 + (v - 1.5) * 0.0015
		steps[v] = TAU * _root * pow(2.0, _chord[v] / 12.0) * det / RATE
	var moore := _moore
	var dl_n := _dl.size()
	var dr_n := _dr.size()
	# Locals instead of members in the per-sample loop: GDScript reads them
	# faster, and this loop is most of the app's script time.
	var ph0 := _ph[0]
	var ph1 := _ph[1]
	var ph2 := _ph[2]
	var ph3 := _ph[3]
	var st0 := steps[0]
	var st1 := steps[1]
	var st2 := steps[2]
	var st3 := steps[3]
	var lfo := _lfo
	var lp1 := _lp1
	var lp2 := _lp2
	var nlp := _nlp
	var noise_amp := _noise_amp
	var il := _di % dl_n
	var ir := _di % dr_n
	# Only the grains still sounding are mixed (most slots are silent).
	var live := PackedInt32Array()
	for k in MAX_GRAINS:
		if _g_amp[k] > 0.0005:
			live.append(k)
	var buf := PackedVector2Array()
	buf.resize(n)
	var a := amp0
	for i in n:
		# Drone: four voices of the chord, filtered.
		ph0 += st0
		if ph0 >= TAU: ph0 -= TAU
		ph1 += st1
		if ph1 >= TAU: ph1 -= TAU
		ph2 += st2
		if ph2 >= TAU: ph2 -= TAU
		ph3 += st3
		if ph3 >= TAU: ph3 -= TAU
		var w0 := sin(ph0)
		var w1 := sin(ph1)
		var w2 := sin(ph2)
		var w3 := sin(ph3)
		var s := w0 + w1 + w2 + w3
		if moore:
			s += 0.3 * (w0 * w0 * w0 + w1 * w1 * w1 + w2 * w2 * w2 + w3 * w3 * w3) \
				+ 0.2 * (sin(ph0 * 2.0) + sin(ph1 * 2.0) + sin(ph2 * 2.0) + sin(ph3 * 2.0))
		lfo += lfo_step
		var trem := 0.85 + 0.15 * sin(lfo)
		lp1 += g * (s - lp1)
		lp2 += g * (lp1 - lp2)
		var drone := lp2 * a * trem * 0.4
		a += amp_step
		# Breath noise from dying cells.
		nlp += ng * (randf() * 2.0 - 1.0 - nlp)
		var noise := nlp * noise_amp
		var l := drone + noise
		var r := drone + noise
		# Notes.
		for k in live:
			var ga := _g_amp[k]
			if ga > 0.0005:
				var gp := _g_ph[k] + _g_step[k]
				_g_ph[k] = gp
				var gs := sin(gp) * ga
				_g_amp[k] = ga * _g_dec[k]
				var pan := _g_pan[k]
				l += gs * (1.0 - pan) * 0.5
				r += gs * (1.0 + pan) * 0.5
		# Echo, ping-ponged.
		var el := _dl[il]
		var er := _dr[ir]
		_dl[il] = l + er * fb
		_dr[ir] = r + el * fb
		il += 1
		if il == dl_n: il = 0
		ir += 1
		if ir == dr_n: ir = 0
		l += el * 0.35
		r += er * 0.35
		buf[i] = Vector2(l / (1.0 + absf(l)), r / (1.0 + absf(r)))
	_amp = a
	_ph[0] = ph0
	_ph[1] = ph1
	_ph[2] = ph2
	_ph[3] = ph3
	_lfo = fmod(lfo, TAU)
	_lp1 = lp1
	_lp2 = lp2
	_nlp = nlp
	_di = (_di + n) % (dl_n * dr_n)
	for k in MAX_GRAINS:
		_g_ph[k] = fmod(_g_ph[k], TAU)
	_pb.push_buffer(buf)
