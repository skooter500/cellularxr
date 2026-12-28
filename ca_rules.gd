class_name CARules
extends RefCounted
## Shared rule presets and rule-string helpers for the desktop and XR scenes.
## Rule notation: survive / birth / states / neighbourhood, e.g. "4/4/5/M".

# Seed shapes: 0 cube, 1 sphere, 2 full grid, 3 single cell
# min_d: the lowest seed density the rule survives. Presets keep the Density
# slider's value but raise it to this: rules that need 13+ of 26 neighbours
# to survive empty the grid within ~10 steps below 0.5 (checked offline).
const PRESETS := [
	{"name": "445", "rule": "4/4/5/M", "shape": 0, "r": 12, "d": 0.5},
	{"name": "Amoeba", "rule": "9-26/5-7,12-13,15/5/M", "shape": 0, "r": 10, "d": 0.4},
	{"name": "Architecture", "rule": "4-6/3/2/M", "shape": 0, "r": 6, "d": 0.3},
	{"name": "Builder 1", "rule": "2,6,9/4,6,8-9/10/M", "shape": 0, "r": 6, "d": 0.3},
	{"name": "Builder 2", "rule": "5-7/1/2/M", "shape": 0, "r": 2, "d": 0.3},
	{"name": "Clouds 1", "rule": "13-26/13-14,17-19/2/M", "shape": 2, "r": 0, "d": 0.5, "min_d": 0.5},
	{"name": "Clouds 2", "rule": "12-26/13-14/2/M", "shape": 2, "r": 0, "d": 0.5, "min_d": 0.5},
	{"name": "Construction", "rule": "0-2,4,6-11,13-17,21-26/9-10,16,23-24/2/M", "shape": 0, "r": 8, "d": 0.4},
	{"name": "Coral", "rule": "5-8/6-7,9,12/4/M", "shape": 0, "r": 8, "d": 0.5},
	{"name": "Crystal Growth 1", "rule": "0-6/1,3/2/VN", "shape": 3, "r": 0, "d": 1.0},
	{"name": "Crystal Growth 2", "rule": "1-2/1,3/5/VN", "shape": 3, "r": 0, "d": 1.0},
	{"name": "Diamond Growth", "rule": "5-6/1-3/7/VN", "shape": 3, "r": 0, "d": 1.0},
	{"name": "Expanding Shell", "rule": "6-9,11,13,15-16,18/6-10,13-14,16,18-19,22-25/5/M", "shape": 0, "r": 5, "d": 0.4},
	{"name": "More Structures", "rule": "7-26/4/4/M", "shape": 0, "r": 6, "d": 0.3},
	{"name": "Pulse Waves", "rule": "3/1-3/10/M", "shape": 0, "r": 3, "d": 0.3},
	{"name": "Pyroclastic", "rule": "4-7/6-8/10/M", "shape": 0, "r": 10, "d": 0.4},
	{"name": "Sample 1", "rule": "10-26/5,8-26/4/M", "shape": 0, "r": 8, "d": 0.4},
	{"name": "Shells", "rule": "3,5,7,9,11,15,17,19,21,23-24,26/3,6,8-9,11,14-17,19,24/7/M", "shape": 0, "r": 5, "d": 0.4},
	{"name": "Slow Decay", "rule": "13-26/10-26/3/M", "shape": 0, "r": 12, "d": 0.5, "min_d": 0.5},
	{"name": "Spiky Growth", "rule": "0-3,7-9,11-13,18,21-22,24,26/13,17,20-26/4/M", "shape": 0, "r": 8, "d": 0.5},
	{"name": "Stable Structures", "rule": "13-26/14-19/2/M", "shape": 2, "r": 0, "d": 0.5, "min_d": 0.5},
]


static func parse_set(s: String) -> int:
	var mask := 0
	s = s.strip_edges()
	if s.is_empty():
		return 0
	for part in s.split(",", false):
		part = part.strip_edges()
		var a: int
		var b: int
		if "-" in part:
			var ab := part.split("-")
			if ab.size() != 2 or not ab[0].strip_edges().is_valid_int() or not ab[1].strip_edges().is_valid_int():
				return -1
			a = int(ab[0])
			b = int(ab[1])
		elif part.is_valid_int():
			a = int(part)
			b = a
		else:
			return -1
		if a > b:
			var t := a
			a = b
			b = t
		for i in range(maxi(a, 0), mini(b, 26) + 1):
			mask |= 1 << i
	return mask


static func mask_to_string(mask: int) -> String:
	var parts: PackedStringArray = []
	var i := 0
	while i <= 26:
		if mask & (1 << i):
			var j := i
			while j + 1 <= 26 and mask & (1 << (j + 1)):
				j += 1
			parts.append(str(i) if j == i else ("%d-%d" % [i, j]) if j > i + 1 else "%d,%d" % [i, j])
			i = j + 1
		else:
			i += 1
	return ",".join(parts)


static func rule_string(survive: int, birth: int, states: int, neighborhood: int) -> String:
	return "%s/%s/%d/%s" % [mask_to_string(survive), mask_to_string(birth), states, "M" if neighborhood == 0 else "VN"]


## Parses "S/B/C/N". Returns {} if invalid, else {survive, birth, states, neighborhood}.
static func parse_rule(r: String) -> Dictionary:
	var p := r.strip_edges().split("/")
	if p.size() != 4 or not p[2].strip_edges().is_valid_int():
		return {}
	var s := parse_set(p[0])
	var b := parse_set(p[1])
	if s < 0 or b < 0:
		return {}
	var nb := p[3].strip_edges().to_upper()
	if nb not in ["M", "VN", "N"]:
		return {}
	return {"survive": s, "birth": b, "states": clampi(int(p[2]), 2, 64), "neighborhood": 0 if nb == "M" else 1}
