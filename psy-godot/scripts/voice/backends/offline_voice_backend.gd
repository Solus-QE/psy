class_name OfflineVoiceBackend
extends VoiceBackend
## Scripted voices with no network: the same personas, interests and turn
## limits as the director, using each persona's fallback_lines and replies.
## Keeps the game atmospheric when the voice director is not running.

var _rng := RandomNumberGenerator.new()
var _used: Dictionary = {}
var _counter: int = 0
var _conv_counter: int = 0
## Active conversation: {id, topic, data, participants, turns_left, last, address, background, next_at, importance}
var _conv: Dictionary = {}
var _silence_until: float = 0.0
var _call: Dictionary = {}
var lines_spoken: int = 0
## Milestone 5: the session's recollections (NarrativeRecall) and how many
## remembered lines have been used (they stay rare).
var narrative: Dictionary = {}
var history_lines_spoken: int = 0
## The last remembered line: {text, recollection (record id), slot, values}.
var last_history: Dictionary = {}
var _history_used: Dictionary = {}
const MAX_HISTORY_LINES := 3
## The Voice Council, offline: queued [time, utterance, council item] steps.
var _council_steps: Array = []
## Scales the pauses between council lines (tests speed it up).
var council_pace: float = 1.0
const HISTORY_TOPICS := ["session_started", "watch_activated", "memory_formed", "memory_entered", "interaction", "idle", "player_said"]


func backend_name() -> String:
	return "offline"


func is_ready() -> bool:
	return true


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func start_session(context: Dictionary) -> void:
	_conv = {}
	_used.clear()
	_silence_until = 0.0
	narrative = context.get("narrative", {}) if context.get("narrative") is Dictionary else {}
	history_lines_spoken = 0
	_history_used.clear()


func send_event(kind: String, detail: String = "", data: Dictionary = {}, importance: float = -1.0) -> void:
	var imp := importance if importance >= 0.0 else _default_importance(kind)
	if kind == "entity_arrived":
		_end("entity_arrived")
		var best: VoicePersona = null
		for p: VoicePersona in personas.values():
			if best == null or p.interest(kind) > best.interest(kind):
				best = p
		if best:
			_open(kind, detail, data, [best.id], 1, imp, false)
		_silence_until = _now() + 20.0
		return
	if not _call.is_empty() or _now() < _silence_until:
		return
	if not _conv.is_empty():
		if imp < float(_conv.importance):
			return
		_end("preempted")
	var scored: Array = []
	for p: VoicePersona in personas.values():
		scored.append([p.interest(kind) * (0.6 + 0.8 * _rng.randf()), p.id])
	scored.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var responders: Array = []
	for s: Array in scored:
		if s[0] >= 0.35 and responders.size() < 2:
			responders.append(s[1])
	if responders.is_empty() and imp >= 0.7 and not scored.is_empty():
		responders.append(scored[0][1])
	if responders.is_empty():
		return
	var turns := clampi(responders.size() + roundi(imp * 2.0) + _rng.randi_range(0, 1), 1, config.offline_max_turns if config else 4)
	var addr := imp >= 0.7 or kind == "player_said" or _rng.randf() < 0.2
	_open(kind, detail, data, responders, turns, imp, addr)


func _default_importance(kind: String) -> float:
	match kind:
		"watch_activated", "entity_arrived": return 1.0
		"memory_entered": return 0.9
		"memory_left", "memory_formed", "player_said": return 0.8
		"memory_deteriorating", "entity_approach": return 0.7
		"session_started": return 0.5
		"world_shift": return 0.4
		"interaction": return 0.3
		"idle": return 0.25
	return 0.6


func _open(kind: String, detail: String, data: Dictionary, participants: Array, turns: int, imp: float, addr: bool) -> void:
	_conv_counter += 1
	_conv = {"id": "oc%d" % _conv_counter, "topic": kind, "detail": detail, "data": data,
		"participants": participants, "turns_left": turns, "last": &"", "address": addr,
		"addressed": false, "background": imp < 0.5, "next_at": _now() + _rng.randf_range(0.3, 1.0), "importance": imp}
	conversation_changed.emit({"event": "start", "id": _conv.id, "topic": kind, "participants": participants})


func _end(reason: String) -> void:
	if _conv.is_empty():
		return
	conversation_changed.emit({"event": "end", "id": _conv.id, "topic": _conv.topic, "end_reason": reason})
	_conv = {}


func start_conversation(topic: String, participants: Array = [], turns: int = 4, background: bool = false) -> void:
	var ids: Array = participants.filter(func(x: Variant) -> bool: return personas.has(StringName(str(x)))).map(
		func(x: Variant) -> StringName: return StringName(str(x)))
	if ids.is_empty():
		var all: Array = personas.keys()
		all.shuffle()
		ids = all.slice(0, 2)
	_end("replaced")
	_silence_until = 0.0
	_open("custom", topic, {}, ids, clampi(turns, 1, 8), 0.3 if background else 0.6, false)


func stop_all() -> void:
	_end("stopped")


func silence(seconds: float) -> void:
	_end("silence")
	_silence_until = _now() + seconds


func address(agent: StringName, prompt: String = "") -> void:
	if not personas.has(agent):
		error_reported.emit("offline", "unknown voice %s" % agent)
		return
	_end("preempted")
	_silence_until = 0.0
	_open("custom", prompt, {}, [agent], 1, 0.8, true)


func _process(_delta: float) -> void:
	if not _council_steps.is_empty():
		_council_tick()
		return
	if _conv.is_empty() or _now() < float(_conv.next_at):
		return
	if int(_conv.turns_left) <= 0:
		_end("finished")
		return
	var speaker := _next_speaker()
	if speaker == &"":
		_end("no speaker")
		return
	var u := _line_for(speaker)
	_conv.turns_left = int(_conv.turns_left) - 1
	_conv.last = speaker
	if u.is_to_player():
		_conv.addressed = true
	var gap := (config.offline_turn_gap if config else 1.2) + u.reading_time() * (0.5 if _conv.background else 0.85)
	_conv.next_at = _now() + gap
	lines_spoken += 1
	utterance.emit(u)
	if int(_conv.turns_left) <= 0:
		_end("finished")


func _next_speaker() -> StringName:
	var parts: Array = _conv.participants
	if _conv.last == &"":
		return parts[0]
	var others := parts.filter(func(p: StringName) -> bool: return p != _conv.last)
	if others.is_empty():
		others = personas.keys().filter(func(p: StringName) -> bool: return p != _conv.last)
	if others.is_empty():
		return &""
	return others[_rng.randi() % others.size()]


func _pick(pool: Array) -> Variant:
	if pool.is_empty():
		return null
	var fresh := pool.filter(func(x: Variant) -> bool: return not _used.has(str(x)))
	var choice: Variant = (fresh if not fresh.is_empty() else pool)[_rng.randi() % (fresh if not fresh.is_empty() else pool).size()]
	_used[str(choice)] = true
	return choice


func _fill(template: String, other: VoicePersona) -> String:
	var values := {
		"blink_count": str(GameState.blink_count),
		"entity_distance": str(roundi(GameState.entity_distance)),
		"other": other.short_name() if other else "you",
	}
	if template.begins_with("{other}") and other:
		template = other.display_name + template.substr(7)
	return template.format(values)


func _line_for(speaker: StringName) -> VoiceUtterance:
	var p: VoicePersona = personas[speaker]
	var other: VoicePersona = personas.get(_conv.last)
	var want_player: bool = bool(_conv.address) and not bool(_conv.addressed) \
			and (int(_conv.turns_left) == 1 or _conv.participants.size() == 1 or _conv.last == &"")
	var remembered := _history_line(p, want_player)
	if not remembered.is_empty():
		return _make(p, remembered.text, "player", p.delivery_default, "fg")
	var choice: Variant = null
	if other != null and not p.replies.is_empty() and not want_player:
		choice = _pick(p.replies)
	if choice == null:
		var pool: Array = p.fallback_lines.get(_conv.topic, p.fallback_lines.get("idle", []))
		if want_player:
			var direct := pool.filter(func(x: Variant) -> bool: return x is Dictionary and x.get("to") == "player")
			if direct.is_empty():
				# Anything this voice ever says to the player.
				for lines: Variant in p.fallback_lines.values():
					if lines is Array:
						direct.append_array((lines as Array).filter(func(x: Variant) -> bool: return x is Dictionary and x.get("to") == "player"))
			if not direct.is_empty():
				pool = direct
		choice = _pick(pool)
	if choice == null:
		choice = _pick(p.replies) if not p.replies.is_empty() else "..."
	var line: Dictionary = choice if choice is Dictionary else {"text": str(choice)}
	var to := str(line.get("to", "all"))
	if want_player:
		to = "player"
	elif to == "all" and other != null:
		to = String(other.id)
	return _make(p, _fill(str(line.get("text", "...")), other), to, str(line.get("delivery", p.delivery_default)),
			"bg" if _conv.background else "fg")


## A line that lets something from an earlier playthrough show, or {}. Rare:
## the stage's reference chance (higher on waking), each recollection once,
## at most MAX_HISTORY_LINES per session.
func _history_line(p: VoicePersona, want_player: bool) -> Dictionary:
	if p.history_lines.is_empty() or history_lines_spoken >= MAX_HISTORY_LINES or _conv.is_empty():
		return {}
	if not str(_conv.topic) in HISTORY_TOPICS or not (want_player or _conv.last == &""):
		return {}
	var items: Array = (narrative.get("per_agent", {}) as Dictionary).get(String(p.id), []) if narrative.get("per_agent") is Dictionary else []
	if items.is_empty():
		return {}
	var chance := float(narrative.get("reference_chance", 0.0))
	if _conv.topic == "session_started":
		chance = minf(1.0, chance * 3.0)
	if _rng.randf() >= chance:
		return {}
	for it: Variant in items:
		if not it is Dictionary or _history_used.has(str(it.get("id", ""))):
			continue
		var pool: Variant = p.history_lines.get(str(it.get("slot", "")), [])
		if not pool is Array or (pool as Array).is_empty():
			continue
		var values: Dictionary = it.get("values", {}) if it.get("values") is Dictionary else {}
		var template := str(_pick(pool))
		if (template.contains("{title}") and str(values.get("title", "")) == "") \
				or (template.contains("{object}") and str(values.get("object", "")) == "") \
				or (template.contains("{said}") and str(values.get("said", "")) == ""):
			continue
		_history_used[str(it.get("id", ""))] = true
		history_lines_spoken += 1
		var text := template.format({"title": values.get("title", ""), "object": values.get("object", ""),
			"said": values.get("said", ""), "count": values.get("count", "")})
		text = text.left(1).to_upper() + text.substr(1)
		last_history = {"text": TextUtil.replace_dashes(text), "recollection": it.get("id", ""), "slot": it.get("slot", ""),
			"values": values}
		return last_history
	return {}


func _make(p: VoicePersona, text: String, to: String, delivery: String, priority: String) -> VoiceUtterance:
	_counter += 1
	var u := VoiceUtterance.from_dict({"id": "off-%d" % _counter, "agent": String(p.id), "name": p.display_name,
		"color": p.color.to_html(false), "text": text, "to": to, "delivery": delivery, "priority": priority,
		"conversation_id": _conv.get("id", "") if not _conv.is_empty() else "", "topic": _conv.get("topic", "") if not _conv.is_empty() else "phone_call",
		"tier": "flash" if to == "player" else "lite", "source": "offline", "audio": "none"})
	var target: VoicePersona = personas.get(StringName(to))
	u.to_name = target.display_name if target else to
	return u


# --- The Voice Council ------------------------------------------------------------------

func say(agent: StringName, text: String) -> void:
	if not personas.has(agent) or text.strip_edges() == "":
		return
	_end("preempted")
	var u := _make(personas[agent], text.strip_edges(), "player", personas[agent].delivery_default, "fg")
	lines_spoken += 1
	utterance.emit(u)


func convene_council(council_id: String, description: String) -> Dictionary:
	if personas.is_empty() or description.strip_edges() == "":
		return {"ok": false, "error": "no voices or no description"}
	var plan := OfflineCouncil.plan(personas, council_id, description)
	_end("council")
	_council_steps.clear()
	var t := _now() + 0.6 * council_pace
	var struck_id := str(plan.strike.get("target", "")) if not plan.strike.is_empty() else ""
	var accepted: Array = []
	for c: Dictionary in plan.contributions:
		_council_steps.append([t, c.agent, c.line, {"type": "council", "event": "contribution", "council_id": council_id, "contribution": c}])
		t += ((config.offline_turn_gap if config else 1.2) + str(c.line).length() / 15.0 * 0.85) * council_pace
		if c.id != struck_id:
			accepted.append(c)
	if not plan.strike.is_empty():
		_council_steps.append([t, plan.strike.agent, plan.strike.line, {"type": "council", "event": "strike", "council_id": council_id, "strike": plan.strike}])
		t += ((config.offline_turn_gap if config else 1.2) + str(plan.strike.line).length() / 15.0 * 0.85) * council_pace
	_council_steps.append([t, "", "", {"type": "council", "event": "done", "council_id": council_id,
		"members": plan.members.map(func(m: StringName) -> String: return String(m)),
		"contributions": accepted, "struck": [] if plan.strike.is_empty() else [plan.strike]}])
	return {"ok": true, "error": "", "members": plan.members}


func _council_tick() -> void:
	while not _council_steps.is_empty() and _now() >= float(_council_steps[0][0]):
		var step: Array = _council_steps.pop_front()
		var agent := StringName(str(step[1]))
		if personas.has(agent):
			var u := _make(personas[agent], str(step[2]), "all", personas[agent].delivery_default, "fg")
			u.topic = "memory_forming"
			u.tier = "flash"
			lines_spoken += 1
			utterance.emit(u)
		council_event.emit(step[3])


# --- Phone ----------------------------------------------------------------------------

func _caller(agent: StringName) -> VoicePersona:
	if personas.has(agent):
		return personas[agent]
	for p: VoicePersona in personas.values():
		if p.has_phone():
			return p
	return personas.values()[0] if not personas.is_empty() else null


func _phone_line(stage: String) -> VoiceUtterance:
	var p: VoicePersona = personas[_call.agent]
	var defaults := {"opening": ["Describe a place for me. Somewhere you imagined once. Go ahead."],
		"follow_up": ["Stay on the line a second longer. What stood out inside it, any light, sign, or focal thing?",
			"And the light? What was waiting at the far end of that place?"],
		"closing": ["Thank you. It's filed. You'll find it behind the glass."]}
	var pool: Array = p.phone.get(stage, defaults[stage])
	var u := _make(p, str(_pick(pool)), "player", "speak", "phone")
	u.call_id = _call.id
	u.tier = "flash"
	return u


func call_start(agent: StringName = &"") -> Dictionary:
	var p := _caller(agent)
	if p == null:
		return {"ok": false, "error": "no voices"}
	_end("phone call")
	_call = {"id": "offcall-%d" % Time.get_ticks_msec(), "agent": p.id, "answers": []}
	return {"ok": true, "call_id": _call.id, "agent": p.id, "line": _phone_line("opening")}


func call_reply(call_id: String, text: String) -> Dictionary:
	if _call.is_empty() or _call.id != call_id:
		return {"ok": false, "error": "no such call"}
	var clean := text.strip_edges().left(1500)
	if clean == "":
		return {"ok": false, "error": "the reply is empty"}
	(_call.answers as Array).append(clean)
	var stage := "follow_up" if (_call.answers as Array).size() == 1 and clean.split(" ", false).size() < 12 else "closing"
	return {"ok": true, "line": _phone_line(stage), "done": stage == "closing"}


func call_end(call_id: String) -> Dictionary:
	if _call.is_empty() or _call.id != call_id:
		return {"ok": false, "error": "no such call"}
	var answers: Array = _call.answers
	_call = {}
	return {"ok": true, "transcript": "\n".join(PackedStringArray(answers)), "answers": answers}


func status() -> Dictionary:
	return {"backend": "offline", "conversation": _conv.get("id", "") if not _conv.is_empty() else "",
		"lines": lines_spoken, "silenced": _now() < _silence_until}
