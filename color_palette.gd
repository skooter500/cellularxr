extends Node

## Central place to edit the app's color language.
##
## Every knob (analog.gd) and button (button.gd) picks its in/out color pair
## from here instead of rolling its own random hue. Each control gets a hue
## *within* its role's band (what "volume" vs "filter" etc. looks like),
## chosen deterministically from the control's own path in the scene tree —
## so colors are fixed across launches (no reshuffling on reload) but still
## differ control-to-control, and differ between two instances of the same
## instrument in the same room, since their ancestor names differ. That's
## what gives each sequencer its own distinct, stable palette.

const SATURATION := 1.0
const VALUE := 1.0
const ALPHA := 0.5

## hue band, as [min, max] on the 0..1 hue wheel, per functional role.
## Unrecognized controls fall back to "misc" (the old fully-random behavior).
## Deliberately light on red/green: those two hues used to dominate (filter,
## envelope, instrument, pan, pattern, transpose1 and transpose2 all used to
## sit between hue 0.0 and 0.45). Warm hues are now down to a handful of
## roles and the rest is spread through cyan/blue/violet/pink, which also
## used to be underused.
##
## "transport" used to be one narrow band covering stop_start, forwards,
## backwards, ping_pong, rewind, loop_button and clear — they all read as
## the same shade of red. Split into rewind/clear/play_pause, plus a
## dedicated role each for forwards/backwards/ping_pong (those three used to
## share one "direction" band and still all looked red together) — spread
## around the wheel instead of stacked together.
const ROLE_HUE_BANDS := {
	"forwards": [-0.011, 0.011],
	"filter_high": [0.037, 0.059],
	"rewind": [0.084, 0.106],
	"instrument": [0.132, 0.154],
	"mode": [0.179, 0.201],
	"backwards": [0.227, 0.249],
	"pan": [0.275, 0.297],
	"pattern": [0.322, 0.344],
	"filter_low": [0.418, 0.440],
	"volume": [0.465, 0.487],
	"pitch": [0.513, 0.535],
	"transpose1": [0.560, 0.582],
	"ping_pong": [0.608, 0.630],
	"fx_mix": [0.656, 0.678],
	"tempo": [0.703, 0.725],
	"transpose2": [0.751, 0.773],
	"envelope": [0.799, 0.821],
	"record": [0.846, 0.868],
	"play_pause": [0.894, 0.916],
	"save": [0.941, 0.963],
	# --- "Fixed identity" action/tab buttons ---
	# These all sit on the same panel at once (flip, mute, clear, and the
	# category tabs), so they're zero-width — every instance renders the
	# exact same color, not just the same family — and spread as close to
	# 45° apart around the wheel as the knob bands above allow, deliberately
	# skipping ~90°-160° (pan/pattern/filter_low territory) since anything
	# dropped in there reads as "green" regardless of what's next to it.
	# That's also why they're declared together instead of near their
	# thematic knob cousins: picking hues in isolation is how flip_button,
	# clear and mute all ended up green in the first place.
	"flip_button": [0.166, 0.166],
	"category_general": [0.021, 0.021],
	"category_tuning": [0.262, 0.262],
	"category_sequence": [0.500, 0.500],
	"mute": [0.595, 0.595],
	"category_instrument": [0.6905, 0.6905],
	"category_pattern": [0.786, 0.786],
	"clear": [0.9285, 0.9285],
	# Every minimize cube (drums, both sequencers, the samplers rack) reads
	# as the same button regardless of which instrument it belongs to, so —
	# unlike the sequencer grid's own per-instrument colors — it gets one
	# fixed identity hue too. Sits in the gap between category_general and
	# flip_button, clear of the green zone both of those already bracket.
	"minimize": [0.093, 0.093],
	# Lobby buttons. They only ever share a panel with each other (and
	# Record, "record" above at ~305°), so they just need to be far apart,
	# out of the purple zone and readable under their cyan labels. Without
	# these they fell into "misc" and all hashed to violet (277°-292°) —
	# Learn read as "red" on the headset. Learn is a toggle (reads "Home"
	# during a demo), so its ON colour is the complement: amber -> blue.
	"learn": [0.11, 0.11],       # amber
	"play_lobby": [0.36, 0.36],  # green: go
	"developer": [0.58, 0.58],   # blue
	"misc": [0.0, 1.0],
}

## Ordered (substring, role) pairs, most specific first — the first
## substring found in a node's name wins. Anything that matches nothing
## falls back to "misc".
const NAME_ROLE_ALIASES := [
	# Lobby buttons (tutorial_start.tscn): fixed identity hues, see ROLE_HUE_BANDS.
	["learn", "learn"],
	["play", "play_lobby"],
	["developer", "developer"],
	["generalsettings", "category_general"],
	["tuningsettings", "category_tuning"],
	["sequencesettings", "category_sequence"],
	["patternsettings", "category_pattern"],
	["instsettings", "category_instrument"],
	["mute", "mute"],
	["mic_vol", "volume"],
	["vol", "volume"],
	["lowpass", "filter_low"],
	["low_cut", "filter_low"],
	["low_res", "filter_low"],
	["highpass", "filter_high"],
	["high_cut", "filter_high"],
	["high_res", "filter_high"],
	["gate", "envelope"],
	["vel", "envelope"],
	["steps", "pattern"],
	["transpose1", "transpose1"],
	["transpose2", "transpose2"],
	["semi_analog", "pitch"],
	["note_up", "pitch"],
	["note_down", "pitch"],
	["up_semi", "pitch"],
	["down_semi", "pitch"],
	["mode_analog", "mode"],
	["scale_up", "mode"],
	["scale_down", "mode"],
	["tempo", "tempo"],
	["reverb", "fx_mix"],
	["delay_mix", "fx_mix"],
	["chorus", "fx_mix"],
	["category", "instrument"],
	["rand_instr", "instrument"],
	["rand_inst", "instrument"],
	["rand_mode", "instrument"],
	["rand_oct", "instrument"],
	["drum_type", "instrument"],
	["analog0", "instrument"],
	["analog1", "instrument"],
	["analog2", "instrument"],
	["analog3", "instrument"],
	["inst", "instrument"],
	["pan", "pan"],
	["record", "record"],
	["save_slot", "save"],
	["save_mode", "save"],
	["stop_start", "play_pause"],
	["start_stop", "play_pause"],
	["forwards", "forwards"],
	["backwards", "backwards"],
	["ping_pong", "ping_pong"],
	["rewind", "rewind"],
	["rew_button", "rewind"],
	["loop_button", "rewind"],
	["flip_button", "flip_button"],
	["clear", "clear"],
	["minimize", "minimize"],
	["up", "pitch"],
	["down", "pitch"],
]

## "Slot sets" — groups of numbered buttons (e.g. "record_me".."record_me8",
## "save_slot1".."save_slot8") where each member needs a color clearly
## different from its siblings, so they get fixed, evenly-spaced hues
## instead of a random draw from a shared band (which would make them all
## look like near-identical shades of the same color). Each entry is
## [name_prefix, count, phase] — phase offsets where the set starts on the
## hue wheel so sets that can appear in the same room together (record_me*
## and save_slot* both show up on a sequencer with its center console) don't
## land on the same hues at the same index.
const SLOT_SETS := [
	["record_me", 8, 0.0],
	["save_slot", 8, 0.0625],
]

func role_for_name(node_name: String) -> String:
	var n := node_name.to_lower()
	for pair in NAME_ROLE_ALIASES:
		if n.contains(pair[0]):
			return pair[1]
	return "misc"

func _slot_hue(node_name: String):
	var n := node_name.to_lower()
	for entry in SLOT_SETS:
		var prefix: String = entry[0]
		if not n.begins_with(prefix):
			continue
		var suffix := n.substr(len(prefix))
		var index := 0
		if suffix != "":
			if not suffix.is_valid_int():
				continue
			index = int(suffix) - 1
		var count: int = entry[1]
		var phase: float = entry[2]
		return phase + float(index) / float(count)
	return null

func _pair_from_hue(hue: float) -> Dictionary:
	hue = fmod(hue + 1.0, 1.0)
	var out_c := Color.from_hsv(hue, SATURATION, VALUE, ALPHA)
	var in_c := Color.from_hsv(fmod(hue + 0.5, 1.0), SATURATION, VALUE, ALPHA)
	return {"in": in_c, "out": out_c}

## Deterministic 0..1 value derived from a string — same input, same output,
## every run. This is what keeps each control's color fixed across launches
## instead of reshuffling like a fresh randf() would.
func _unit_from_key(key: String) -> float:
	var h := hash(key)
	return float(abs(h) % 1000000) / 1000000.0

## A key that's stable across launches (the scene structure doesn't change)
## but differs between two instances of the same instrument in the same
## room, since their ancestor names differ — e.g. "Drums/pickable/.../vol"
## vs "Sequencer/pickable/.../vol".
func _key_for_node(node: Node) -> String:
	var tree := node.get_tree()
	if tree and tree.current_scene:
		return str(tree.current_scene.get_path_to(node))
	return str(node.get_path())

func _hue_for_role(role: String, key: String) -> float:
	var band: Array = ROLE_HUE_BANDS.get(role, ROLE_HUE_BANDS["misc"])
	var t := _unit_from_key(key)
	return band[0] + t * (band[1] - band[0])

func _pair_for_role(role: String, key: String) -> Dictionary:
	return _pair_from_hue(_hue_for_role(role, key))

## Same hue for both states, differing only in alpha — for a button whose
## color is its identity (which settings category this is) rather than a
## momentary touch/toggle flash. A complementary-hue swap (_pair_from_hue)
## would mean the category's own color only shows up while it's NOT
## selected, and selecting it jumps to an unrelated hue.
##
## The dim multiplier matches _row_dimmed's 0.25 in sequencer2.gd (muted/
## stopped rows) so "de-emphasized" reads as the same amount of fade
## everywhere in the app, not a one-off value picked for this button alone.
const DIM_ALPHA_MULT := 0.25

func _dim_pair_from_hue(hue: float) -> Dictionary:
	hue = fmod(hue + 1.0, 1.0)
	var bright := Color.from_hsv(hue, SATURATION, VALUE, ALPHA)
	var dim := Color.from_hsv(hue, SATURATION, VALUE, ALPHA * DIM_ALPHA_MULT)
	return {"in": bright, "out": dim}

func pair_for_node(node: Node) -> Dictionary:
	var slot_hue = _slot_hue(node.name)
	if slot_hue != null:
		return _pair_from_hue(slot_hue)
	var role := role_for_name(node.name)
	if role.begins_with("category_"):
		return _dim_pair_from_hue(_hue_for_role(role, _key_for_node(node)))
	return _pair_for_role(role, _key_for_node(node))

## The sequencer grid's in/out/hit/step palette draws from one fixed set of
## 4 well-separated hues — orange, green, blue, red — with NO purple/violet/
## magenta/pink anywhere in the set (that whole ~260°-345° arc is off limits).
## Squeezing in per-instance variety by sliding this set continuously made
## every instance's "first" hue cluster in the same narrow band (every
## sequencer and the drums all started on the same greeny yellow) — so
## instead each instance picks a deterministic *rotation* of this fixed set,
## which member lands on "in" vs "out" vs "hit" vs "step". Same 4 hues
## everywhere, but which one is first differs per instrument, so they're
## distinguishable from each other.
##
## bus_num % 4 means rotations for the 3 real instruments (Sequencer 1/2 =
## bus 3/4, Drums = bus 5) are always adjacent, so every pair of hues that
## sit next to each other in this array — including wrapping from the last
## entry back to the first — is structurally guaranteed to be compared
## side-by-side at some role between two real instruments; array order can't
## avoid that, only the gap in degrees can. Blue and green are the pair that
## actually blends together at a glance (both cool, both desaturate the same
## way over a dark XR background), so they get the widest gap here (113°).
## Blue is also kept a good 18° short of the purple boundary rather than
## right up against it, because _beat_group_shade (sequencer2.gd) rotates
## hue by another 18° on alternating beat groups — without that margin the
## shifted stripe would drift into violet on whichever instrument's grid
## lands on blue. Red sits close to orange in hue (34° apart, tighter than
## ideal) but that pair reads fine in practice — warm hues stay visually
## distinct even at closer spacing — and pulling red any further from orange
## would only push it back toward the excluded purple/pink zone.
const GRID_HUES := [0.083, 0.306, 0.620, 0.990]  # orange, green, blue, red

func grid_hue_family(node: Node) -> Array:
	var n := GRID_HUES.size()
	var rotation: int
	if "bus_num" in node and node.bus_num > 0:
		# Buses are hardcoded per instrument (Sequencer 1/2/Drums = 3/4/5) and
		# guaranteed distinct within a room, so index straight off bus_num.
		# Hashing the scene path had only 4 rotations to spread 3 instances
		# across and no guarantee against collision — which is exactly what
		# happened: every sequencer and the drums came out blue.
		rotation = node.bus_num % n
	else:
		rotation = int(_unit_from_key(_key_for_node(node) + "|grid") * n) % n
	var hues := []
	for i in range(n):
		hues.append(GRID_HUES[(i + rotation) % n])
	return hues
