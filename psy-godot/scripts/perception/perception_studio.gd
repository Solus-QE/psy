class_name PerceptionStudio
extends Node
## Words -> perception. A description of what someone saw or felt becomes a
## reading (a level per effect family, and which phrase drove which effect),
## and the room is shown that way through PerceptionDirector.override.
##
##   describe(text)            a fresh reading
##   describe(text, true)      refine the current one ("less colour, more breathing")
##   set_family(f, v)          adjust one effect by hand (the studio's sliders)
##   compare(on)               hold to see the room as it is
##   clear()                   fade back
##
## Interpreters: the AI reading (memory proxy /v1/perception) when the proxy
## answers, else the offline keyword reading; every result is validated by
## PerceptionReading.sanitize(). Nothing is saved.

signal reading_changed(reading: Dictionary) ## {} once cleared
signal status_changed(busy: bool, text: String)

const EVENT_KIND := "perception_described"
const EVENT_GAP := 20.0

var director: PerceptionDirector
var voice_system: VoiceSystem
## false: offline reading only (tests).
var prefer_llm: bool = true
## The current reading: {text, families, phrases, summary, source, adjusted}.
var reading: Dictionary = {}
var busy: bool = false
var history: Array = [] ## previous readings this session (text + summary), newest last

var _last_event: float = -1000.0


func _ready() -> void:
	if director == null:
		director = PerceptionDirector.current


func is_active() -> bool:
	return not reading.is_empty() and director != null and director.override.active


## Coroutine. Returns the applied reading, or {} on failure.
func describe(text: String, refine: bool = false) -> Dictionary:
	var desc := text.strip_edges().left(PerceptionReading.MAX_DESCRIPTION)
	if desc == "" or busy:
		return {}
	busy = true
	status_changed.emit(true, "Reading what you saw...")
	var previous := reading if refine else {}
	var interpreters: Array[PerceptionInterpreter] = []
	if prefer_llm and await LlmPerceptionInterpreter.proxy_alive(self):
		interpreters.append(LlmPerceptionInterpreter.new())
	interpreters.append(HeuristicPerceptionInterpreter.new())
	var result := {}
	var note := ""
	for interp in interpreters:
		var r: Dictionary = await interp.interpret(desc, previous, self)
		if not bool(r.get("ok", false)):
			note = str(r.get("error", ""))
			continue
		var clean := PerceptionReading.sanitize(r.raw, desc)
		result = {
			"text": desc,
			"families": clean.families,
			"phrases": clean.phrases,
			"summary": clean.summary,
			"source": str(r.source),
			"refined": refine and not previous.is_empty(),
			"adjusted": false,
		}
		break
	busy = false
	if result.is_empty():
		status_changed.emit(false, "Couldn't read that. %s" % note.left(80))
		return {}
	_apply(result)
	status_changed.emit(false, result.summary)
	return result


## Show a reading that was produced elsewhere (tests, presets). Validates it.
func show_reading(raw: Dictionary, text: String, source: String = "given") -> Dictionary:
	var clean := PerceptionReading.sanitize(raw, text)
	var r := {"text": text, "families": clean.families, "phrases": clean.phrases,
		"summary": clean.summary, "source": source, "refined": false, "adjusted": false}
	_apply(r)
	return r


func set_family(family: String, value: float) -> void:
	if reading.is_empty() or not PerceptionFamilies.is_family(family):
		return
	reading.families[family] = clampf(value, 0.0, 1.0)
	reading.adjusted = true
	reading.summary = PerceptionReading.summarize(reading.families)
	if director:
		director.override.set_target(family, value)
	reading_changed.emit(reading)


func compare(on: bool) -> void:
	if director:
		director.override.compare(on)


func clear() -> void:
	if director:
		director.override.release()
	if not reading.is_empty():
		reading = {}
		reading_changed.emit({})


func _apply(r: Dictionary) -> void:
	reading = r
	history.append({"text": r.text, "summary": r.summary})
	if history.size() > 12:
		history.pop_front()
	if director == null:
		director = PerceptionDirector.current
	if director:
		director.override.apply(r.families)
		director.pulse_limited(0.2)
	reading_changed.emit(reading)
	_tell_voices(r)


func _tell_voices(r: Dictionary) -> void:
	if voice_system == null:
		return
	var now := Time.get_ticks_msec() / 1000.0
	if now - _last_event < EVENT_GAP:
		return
	_last_event = now
	var tops: Array = []
	for f: String in PerceptionReading.top(r.families):
		tops.append(PerceptionFamilies.label(f).to_lower())
	var detail := "The listener described what they see: \"%s\". The room now looks that way: %s" % [
		str(r.text).left(120), str(r.summary)]
	voice_system.post_event(EVENT_KIND, detail.left(300), {"effects": ", ".join(tops), "words": str(r.text).left(160)}, 0.7)
