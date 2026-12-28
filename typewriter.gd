class_name Typewriter
extends Node

## Types text into a Label3D one character at a time, like skuarewave's
## console (its DebugLog / typewriter.gd). type() replaces what's showing
## and starts over; append() adds to the queue; clear() blanks the label
## and drops anything pending. A line break is folded into the next real
## character so it doesn't cost a beat of its own.

signal finished   # everything queued has been typed

var label: Label3D
var chars_per_second := 40.0
## Show only the newest this many lines, so the text scrolls up as it
## types, like skuarewave's console (0 = show everything).
var max_lines := 0
var _shown := ""
var _pending := ""
var _acc := 0.0


func type(text: String) -> void:
	_shown = ""
	_pending = text
	_acc = 0.0
	if label:
		label.text = ""


func append(text: String) -> void:
	_pending += text


func clear() -> void:
	_shown = ""
	_pending = ""
	_acc = 0.0
	if label:
		label.text = ""


func is_done() -> bool:
	return _pending.is_empty()


func _process(delta: float) -> void:
	if _pending.is_empty():
		return
	_acc += delta * chars_per_second
	var n := int(_acc)
	if n <= 0:
		return
	_acc -= n
	while n > 0 and not _pending.is_empty():
		var ch := _pending.substr(0, 1)
		_pending = _pending.substr(1)
		_shown += ch
		if ch != "\n":
			n -= 1
	if label:
		if max_lines > 0:
			var lines := _shown.split("\n")
			label.text = "\n".join(lines.slice(maxi(0, lines.size() - max_lines)))
		else:
			label.text = _shown
	if _pending.is_empty():
		finished.emit()
