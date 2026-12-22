extends Node
## Frame-rate investigation log (autoload `PerfLog`). Prints `PERF:` lines
## to logcat and appends the same lines to user://perf_log.txt (logcat on
## Android XR rolls over within minutes):
##   - once: the display refresh rate and the physics rate
##   - every SUMMARY_SEC: average/lowest fps, the worst frame, hitch count
##   - on every hitch (a frame over HITCH_FACTOR x the display's frame
##     time): how long it took, where the time went (script/process,
##     physics, render CPU and GPU) and what the app had just been asked
##     to do - PerfLog.mark("...") calls placed at the actions worth
##     knowing about (button touches, flip, minimize, Play/Home, demo...).
## Pull the file with:
##   adb exec-out run-as org.tunepal.sKuarewave cat files/perf_log.txt
## Turn off (ENABLED) or remove the autoload for a release.

const ENABLED := false
const SUMMARY_SEC := 5.0
const HITCH_FACTOR := 1.6
const MARK_KEEP_SEC := 1.5
const START_GRACE_SEC := 3.0   # loading frames aren't hitches
const FILE_PATH := "user://perf_log.txt"

var _budget_ms := 1000.0 / 72.0
var _rate_known := false
var _marks: Array = []          # [msec, text]
var _file: FileAccess
var _t := 0.0
var _sum_t := 0.0
var _frames := 0
var _worst_ms := 0.0
var _hitches := 0
var _last_usec := 0
var _vp_rid: RID

func _ready() -> void:
	if not ENABLED:
		set_process(false)
		return
	process_priority = -1000
	_file = FileAccess.open(FILE_PATH, FileAccess.WRITE)
	_vp_rid = get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(_vp_rid, true)
	_out("start %s, physics %d Hz, %s" % [Time.get_datetime_string_from_system(), Engine.physics_ticks_per_second, OS.get_model_name()])

## Note something the app was just asked to do; a hitch within
## MARK_KEEP_SEC reports it.
func mark(text: String) -> void:
	if not ENABLED:
		return
	_marks.append([Time.get_ticks_msec(), text])
	if _marks.size() > 24:
		_marks.pop_front()

func _out(line: String) -> void:
	print("PERF: " + line)
	if _file:
		_file.store_line("%8.2f  %s" % [_t, line])
		_file.flush()

func _find_rate() -> void:
	var xr := XRServer.find_interface("OpenXR")
	if xr == null or not xr.is_initialized():
		return
	var rate: float = xr.get_display_refresh_rate()
	if rate <= 0.0:
		return
	_rate_known = true
	_budget_ms = 1000.0 / rate
	_out("display %.1f Hz (%.1f ms a frame), rates offered %s, physics %d Hz, render target %s" % [
			rate, _budget_ms, str(xr.get_available_display_refresh_rates()),
			Engine.physics_ticks_per_second, str(xr.get_render_target_size())])

func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if _last_usec == 0:
		_last_usec = now
		return
	var ms := (now - _last_usec) / 1000.0
	_last_usec = now
	_t += ms / 1000.0
	if not _rate_known and _t > 1.0:
		_find_rate()
	if _t < START_GRACE_SEC:
		return
	_frames += 1
	_sum_t += ms / 1000.0
	_worst_ms = maxf(_worst_ms, ms)
	if ms > _budget_ms * HITCH_FACTOR:
		_hitches += 1
		_report_hitch(ms)
	if _sum_t >= SUMMARY_SEC:
		_out("%.0f s: fps avg %.1f, worst frame %.1f ms, hitches %d, draw calls %d, objects %d, physics pairs %d" % [
				_sum_t, _frames / _sum_t, _worst_ms, _hitches,
				int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
				int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)),
				int(Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS))])
		_sum_t = 0.0
		_frames = 0
		_worst_ms = 0.0
		_hitches = 0

func _report_hitch(ms: float) -> void:
	var now_ms := Time.get_ticks_msec()
	var recent: PackedStringArray = []
	for m: Array in _marks:
		var age: float = (now_ms - int(m[0])) / 1000.0
		if age <= MARK_KEEP_SEC:
			recent.append("%s (%.2f s ago)" % [m[1], age])
	_out("HITCH %.1f ms (%.1f frames) | script %.1f, physics %.1f, render cpu %.1f, gpu %.1f | %s" % [
			ms, ms / _budget_ms,
			Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
			RenderingServer.viewport_get_measured_render_time_cpu(_vp_rid) + RenderingServer.get_frame_setup_time_cpu(),
			RenderingServer.viewport_get_measured_render_time_gpu(_vp_rid),
			"after: " + ", ".join(recent) if not recent.is_empty() else "nothing marked"])
