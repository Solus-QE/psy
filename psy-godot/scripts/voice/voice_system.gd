class_name VoiceSystem
extends VoiceAgentRegistry
## The AI voices, game side (node Integrations/VoiceAgents).
##
##   game signals ─▶ VoiceEventBridge ─▶ post_event ─▶ backend
##   backend (DirectorVoiceBackend │ OfflineVoiceBackend) ─▶ lines
##   lines ─▶ audio (TTS from the director │ VoiceSynth placeholder)
##         ─▶ VoiceStage (3D placement, buses, overlap) ─▶ VoiceSubtitles
##   phone ─▶ InGameTelephonyBridge ─▶ PhoneMemoryHandoff ─▶ MemorySystem (M2)
##
## The voices never move the player, change physics or touch GameState. Since
## Milestone 7 they may *propose* additions to a forming memory (the Voice
## Council: start_council / council_result); the game validates every proposal
## (CouncilMerger, MemorySpecValidator) before anything is built. If the director is not running (or stops), the offline backend
## takes over and the director is re-probed every `probe_interval` seconds.
## Keeps the VoiceAgentRegistry API (register / get_agent / agents / relay).

signal utterance_received(u: VoiceUtterance)
signal utterance_started(u: VoiceUtterance, length: float)
signal utterance_finished(u: VoiceUtterance)
signal backend_changed(backend_name: String)
## The Voice Council: a contribution, strike or "done" arrived (VoiceBackend.council_event).
signal council_event(item: Dictionary)

const CONFIG_PATH := "res://config/voice_config.tres"
const ENV_URL := "PSY_VOICE_DIRECTOR_URL"

@export var memory_system: MemorySystem
@export var player: Player
@export var stage: VoiceStage
@export var subtitles: VoiceSubtitles
@export var telephony: InGameTelephonyBridge

var config: VoiceConfig
var personas: Dictionary = {} # StringName -> VoicePersona
var backend: VoiceBackend
var offline: OfflineVoiceBackend
var director: DirectorVoiceBackend
var bridge: VoiceEventBridge
var session_log := VoiceSessionLog.new()
var council := VoiceCouncil.new()
var muted: Dictionary = {}
## "", "smoke", "memory" or "voice"
var test_mode: String = ""
var allow_director: bool = true
var auto_call_done: bool = false
var director_url: String = ""
var lines_heard: int = 0
var _seen: Dictionary = {}
var _seen_order: Array[String] = []
var _probe_left: float = 0.0
var _probing: bool = false
var _phone_callbacks: Dictionary = {} # utterance id -> Callable
var _auto_room_time: float = 0.0
## The narrative context last sent to the voices (F10 panel, tests).
var last_narrative: Dictionary = {}
var _offered_session: String = ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	config = load(CONFIG_PATH) as VoiceConfig
	if config == null:
		config = VoiceConfig.new()
	# A linked desktop build talks to the hosted site (ServiceEndpoints).
	# The environment and --voice-url still win.
	director_url = ServiceEndpoints.voice_url(config.director_url)
	if OS.get_environment(ENV_URL) != "":
		director_url = OS.get_environment(ENV_URL)
	var explicit_url := false
	for arg in OS.get_cmdline_user_args():
		if arg == "--smoke-test":
			test_mode = "smoke"
		elif arg == "--memory-test":
			test_mode = "memory"
		elif arg == "--voice-test":
			test_mode = "voice"
		elif arg == "--phone-test":
			test_mode = "phone"
		elif arg == "--narrative-test":
			test_mode = "narrative"
		elif arg == "--council-test":
			test_mode = "council"
		elif arg.begins_with("--restart-e2e"):
			test_mode = "e2e"
		elif arg.begins_with("--voice-url="):
			director_url = arg.trim_prefix("--voice-url=")
			explicit_url = true
	# Automated tests run offline unless a director URL is given explicitly.
	allow_director = config.enabled and (test_mode == "" or explicit_url)

	personas = VoicePersona.load_all()
	for p: VoicePersona in personas.values():
		var a := VoiceAgent.new(p.id, p.persona_text)
		a.persona_data = p
		a.heard.connect(_on_agent_heard)
		register(a)

	if stage:
		stage.config = config
		if stage.listener == null:
			stage.listener = player
		stage.line_started.connect(_on_line_started)
		stage.line_finished.connect(_on_line_finished)
		stage.line_dropped.connect(func(u: VoiceUtterance, why: String) -> void:
			session_log.add("dropped", "%s: %s" % [u.speaker_name, why], {"id": u.id}))
	if subtitles:
		subtitles.config = config

	offline = OfflineVoiceBackend.new()
	offline.name = "OfflineBackend"
	_setup_backend(offline)
	director = DirectorVoiceBackend.new(director_url)
	director.name = "DirectorBackend"
	_setup_backend(director)
	director.lost.connect(_on_director_lost)
	director.resynced.connect(func() -> void:
		session_log.add("system", "Voice director restarted; new session sent")
		director.resync_session(session_context()))
	_use(offline)
	offline.start_session(session_context())
	MemoryStore.narrative_erased.connect(_on_narrative_erased)

	bridge = VoiceEventBridge.new()
	bridge.name = "EventBridge"
	bridge.system = self
	bridge.memory_system = memory_system
	add_child(bridge)
	session_log.add("system", "Voices: %d personas, director %s" % [personas.size(),
		director_url if allow_director else "disabled (%s)" % (test_mode if test_mode != "" else "config")])
	if allow_director:
		connect_director()


func _setup_backend(b: VoiceBackend) -> void:
	b.personas = personas
	b.config = config
	add_child(b)
	b.utterance.connect(_on_utterance.bind(b))
	b.conversation_changed.connect(func(info: Dictionary) -> void:
		if b == backend:
			session_log.add("conversation", "%s %s (%s)%s" % [info.get("event", ""), info.get("id", ""), info.get("topic", ""),
				(" - " + str(info.get("end_reason"))) if info.has("end_reason") else ""], info))
	b.error_reported.connect(func(source: String, message: String) -> void:
		session_log.add("error", "[%s/%s] %s" % [b.backend_name(), source, message], {"source": source}))
	b.council_event.connect(func(item: Dictionary) -> void:
		council.on_item(item)
		session_log.add("council", "%s %s" % [item.get("event", ""), item.get("council_id", "")], item)
		council_event.emit(item))


func _use(b: VoiceBackend) -> void:
	if backend == b:
		return
	if backend:
		backend.stop_all()
	backend = b
	session_log.add("system", "Voice backend: %s" % b.backend_name())
	backend_changed.emit(b.backend_name())


func backend_name() -> String:
	return backend.backend_name() if backend else "none"


## Try the voice director now (also called periodically while offline).
func connect_director(url: String = "") -> bool:
	if url != "" and url != director_url:
		director_url = url
		director.base_url = url.rstrip("/")
	if _probing:
		return false
	_probing = true
	var ok := await director.probe()
	if ok:
		await director.start_session(session_context())
	_probing = false
	_probe_left = config.probe_interval
	if ok and director.is_ready():
		var h := director.health
		session_log.add("system", "Connected to the voice director: relay %s, llm %s, tts %s" % [
			h.get("relay", {}).get("mode", "?"), h.get("llm", {}).get("mode", "?"), h.get("tts", {}).get("provider", "?")], h)
		_use(director)
		return true
	return false


## Switch to another director (the hosted site after Connect, or back to the
## local one after Disconnect): offline voices until it answers.
func use_director_url(url: String) -> void:
	if url.rstrip("/") == director_url.rstrip("/"):
		return
	disconnect_director()
	director_url = url
	director.base_url = url.rstrip("/")
	session_log.add("system", "Voice director: %s" % ("the hosted site" if ServiceEndpoints.remote_mode() == "desktop" else url))
	if allow_director:
		connect_director()


func disconnect_director() -> void:
	director.stop()
	_use(offline)


func _on_director_lost(reason: String) -> void:
	session_log.add("error", "Voice director lost (%s); offline voices take over." % reason)
	_use(offline)
	_probe_left = config.probe_interval


## What the voices are told at the start of a session. Milestone 5 adds
## `narrative`: a small, per-voice selection of earlier events
## (NarrativeRecall), never the whole history, and `forget_before` so the
## director can purge its logs after the player erased their history.
func session_context() -> Dictionary:
	var offered := {}
	for aid: StringName in personas:
		offered[String(aid)] = MemoryStore.recall("voice/%s" % aid, "offered", [])
	var nar := NarrativeRecall.build(MemoryStore.history, MemoryStore.current_stage(), personas, MemoryStore.session_id, offered)
	nar["reference_chance"] = MemoryStore.reference_chance()
	if _offered_session != MemoryStore.session_id:
		_offered_session = MemoryStore.session_id
		for aid: String in nar.per_agent:
			var ids: Array = (nar.per_agent[aid] as Array).map(func(i: Dictionary) -> String: return str(i.id))
			if not ids.is_empty():
				var prev: Array = offered.get(aid, [])
				MemoryStore.remember("voice/%s" % aid, "offered", (prev + ids).slice(-12))
	last_narrative = nar
	return {"session_count": MemoryStore.session_count(), "known_memories": MemoryStore.memory_titles(4),
		"previous_answers": MemoryStore.phone_descriptions(3), "narrative": nar,
		"forget_before": MemoryStore.erased_at()}


func remember_answer(text: String) -> void:
	var answers: Array = MemoryStore.recall("voice/system", "previous_answers", [])
	answers.append(TextUtil.scrub_private(text).left(400))
	MemoryStore.remember("voice/system", "previous_answers", answers.slice(-3))


## The player erased their history: tell the director to delete its logs, and
## start the voices over with nothing remembered.
func _on_narrative_erased() -> void:
	session_log.add("system", "Narrative history erased")
	if director and director.is_ready():
		var r: Dictionary = await director.request(HTTPClient.METHOD_POST, "/v1/forget", {"erased_at": MemoryStore.erased_at()})
		session_log.add("system" if r.ok else "error", "Director logs %s" % ("deleted" if r.ok else "not deleted: " + str(r.error)))
	offline.start_session(session_context())


# --- Commands ---------------------------------------------------------------------------

func post_event(kind: String, detail: String = "", data: Dictionary = {}, importance: float = -1.0) -> void:
	session_log.add("event", "%s: %s" % [kind, detail.left(160)], {"kind": kind, "data": data})
	if config.enabled and backend:
		backend.send_event(kind, detail, data, importance)


func start_conversation(topic: String, participants: Array = [], turns: int = 4, background: bool = false) -> void:
	session_log.add("system", "Start conversation: %s" % topic)
	backend.start_conversation(topic, participants, turns, background)


func stop_all() -> void:
	session_log.add("system", "Stop all voices")
	backend.stop_all()
	if stage:
		stage.stop_all()


func silence(seconds: float) -> void:
	session_log.add("system", "Silence for %ds" % int(seconds))
	backend.silence(seconds)
	if stage:
		stage.stop_all()


func address_player(agent: StringName, prompt: String = "") -> void:
	backend.address(agent, prompt)


## A voice reacts to the listener touching something it added to a memory.
## Offline it says its own line again; the director writes a new one.
func author_reaction(agent: StringName, label: String, line: String) -> void:
	if not personas.has(agent) or not config.enabled:
		return
	if backend == offline:
		backend.say(agent, line)
	else:
		backend.address(agent, "The listener just touched the %s you left in their memory. You said then: \"%s\". Speak to them about it." % [
			label.left(48), line.left(160)])


# --- The Voice Council (Milestone 7) ------------------------------------------------------

## The voices start adding to a memory that is forming. Returns the council id
## at once (the voices answer over the next seconds); "" if the voices are off.
func start_council(description: String) -> String:
	if not config.enabled or backend == null or description.strip_edges() == "":
		return ""
	var id := council.new_id()
	council.open(id)
	session_log.add("council", "Council %s convened" % id, {"council_id": id})
	_send_council(id, description.strip_edges().left(1200))
	return id


func _send_council(id: String, description: String) -> void:
	var b := backend
	var r: Dictionary = await b.convene_council(id, description)
	if not bool(r.get("ok", false)) and b != offline:
		session_log.add("error", "Council via the director failed (%s); the offline voices take it" % str(r.get("error", "")))
		offline.convene_council(id, description)


## Coroutine: waits until the council is done or `timeout` seconds have passed,
## then returns {"done", "contributions" (accepted), "struck"}.
func council_result(id: String, timeout: float) -> Dictionary:
	if id == "":
		return {"done": true, "contributions": [], "struck": []}
	var deadline := Time.get_ticks_msec() / 1000.0 + maxf(0.0, timeout)
	while not council.is_done(id) and Time.get_ticks_msec() / 1000.0 < deadline and is_inside_tree():
		await get_tree().process_frame
	return {"done": council.is_done(id), "contributions": council.accepted(id), "struck": council.struck(id)}


func set_muted(agent: StringName, on: bool) -> void:
	if on:
		muted[agent] = true
		if stage:
			stage.stop_agent(agent)
	else:
		muted.erase(agent)


func caller_id() -> StringName:
	for p: VoicePersona in personas.values():
		if p.has_phone():
			return p.id
	return personas.keys()[0] if not personas.is_empty() else &""


func is_on_phone() -> bool:
	return telephony != null and telephony.is_busy()


func call_start(agent: StringName) -> Dictionary:
	var r: Dictionary = await backend.call_start(agent)
	if r.ok:
		_mark_seen(r.line.id)
		session_log.add("call", "Call %s from %s" % [r.call_id, r.agent], {"call_id": r.call_id})
	else:
		session_log.add("error", "call start failed: %s" % r.error)
	return r


func call_reply(call_id: String, text: String) -> Dictionary:
	session_log.add("call", "Player: %s" % text.left(200), {"call_id": call_id})
	var r: Dictionary = await backend.call_reply(call_id, text)
	if r.ok:
		_mark_seen(r.line.id)
	else:
		session_log.add("error", "call reply failed: %s" % r.error)
	return r


func call_end(call_id: String) -> Dictionary:
	var r: Dictionary = await backend.call_end(call_id)
	if stage:
		stage.phone_only = false
	session_log.add("call", "Call ended" + (": " + str(r.get("transcript", "")).left(200) if r.ok else ""), r)
	return r


## Play a caller's line on the telephone; `on_done` runs when it has finished.
func play_phone_line(u: VoiceUtterance, on_done: Callable) -> void:
	_mark_seen(u.id)
	_record_line(u)
	if stage == null:
		on_done.call()
		return
	stage.phone_only = true
	_phone_callbacks[u.id] = on_done
	var entry := stage.enqueue(u, personas.get(u.agent))
	_load_audio(entry, backend)


# --- Lines ------------------------------------------------------------------------------

func _mark_seen(id: String) -> bool:
	if _seen.has(id):
		return false
	_seen[id] = true
	_seen_order.append(id)
	if _seen_order.size() > 500:
		_seen.erase(_seen_order.pop_front())
	return true


func _record_line(u: VoiceUtterance) -> void:
	lines_heard += 1
	session_log.add("utterance", "%s -> %s: %s" % [u.speaker_name, u.to_name if u.to != "all" else "all", u.subtitle], {
		"id": u.id, "agent": String(u.agent), "to": u.to, "delivery": u.delivery, "priority": u.priority,
		"tier": u.tier, "source": u.source, "audio": u.audio_status, "conversation": u.conversation_id,
		"topic": u.topic, "via": u.via, "tts_model": u.tts_model})
	utterance_received.emit(u)
	if bridge:
		bridge.note_activity()
	# Narrative history: what the voices said to the player (each voice later
	# remembers its own words, NarrativeRecall). Phone lines are part of the call.
	if u.is_to_player() and not u.is_phone() and u.subtitle.strip_edges() != "":
		MemoryStore.narrative("voice_line", {"agent": String(u.agent), "text": u.subtitle.left(200), "source": u.source.left(40)})


func _on_utterance(u: VoiceUtterance, from: VoiceBackend) -> void:
	if from != backend or u.id == "" or not personas.has(u.agent):
		return
	if u.is_phone():
		return # phone lines are played by the telephone from the call replies
	if not _mark_seen(u.id):
		return
	_record_line(u)
	if muted.has(u.agent) or stage == null:
		return
	if memory_system and memory_system.is_inside() and memory_system.current.is_opening_quiet():
		return
	var entry := stage.enqueue(u, personas[u.agent])
	_load_audio(entry, from)


func _load_audio(entry: Dictionary, from: VoiceBackend) -> void:
	var u: VoiceUtterance = entry.u
	var persona: VoicePersona = entry.persona
	var r: Dictionary = await from.fetch_audio(u) if from and is_instance_valid(from) else {}
	if r.get("stream") != null:
		stage.set_audio(entry, r.stream, r.get("streamer"), str(r.get("info", "tts")))
	else:
		var synth := persona.synth if persona else {}
		stage.set_audio(entry, VoiceSynth.generate(u.text, synth, u.delivery), null, "placeholder")
	entry.u.audio_status = entry.audio


func _on_line_started(u: VoiceUtterance, length: float) -> void:
	if subtitles:
		subtitles.show_line(u, length)
	var agent := get_agent(u.agent)
	if agent:
		agent.speak(u.subtitle)
	utterance_started.emit(u, length)


func _on_line_finished(u: VoiceUtterance) -> void:
	utterance_finished.emit(u)
	if _phone_callbacks.has(u.id):
		var cb: Callable = _phone_callbacks[u.id]
		_phone_callbacks.erase(u.id)
		if cb.is_valid():
			cb.call()


## VoiceAgentRegistry routed speech to the narration channel; voices now have
## their own subtitles, so this is a no-op.
func _on_agent_spoke(_agent_id: StringName, _text: String) -> void:
	pass


## Something said *to* an agent (VoiceAgent.receive / relay()) becomes an event.
func _on_agent_heard(agent_id: StringName, text: String, context: Dictionary) -> void:
	var from := str(context.get("from", "the listener"))
	post_event("player_said" if from == "the listener" else "custom",
		"%s said to %s: \"%s\"" % [from, personas[agent_id].display_name if personas.has(agent_id) else agent_id, text.left(200)],
		{"text": text.left(200), "to": String(agent_id)})


# --- Loop -------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if config.distortion_follows_perception:
		VoiceBuses.set_intensity(GameState.perception_target)
	if allow_director and backend == offline and not _probing:
		_probe_left -= delta
		if _probe_left <= 0.0:
			_probe_left = config.probe_interval
			connect_director()
	_check_auto_call(delta)


func auto_call_ready() -> bool:
	return config.auto_call_enabled and test_mode == "" and not auto_call_done and telephony != null \
			and not telephony.is_busy() and GameState.phase == GameState.Phase.ALTERED \
			and GameState.current_world == GameState.WORLD_ROOM and not GameState.lucid_imagine_mode \
			and player != null and player.movement_enabled \
			and (telephony.blink_controller == null or not telephony.blink_controller.busy) \
			and GameState.world_shift_count >= config.auto_call_after_shifts \
			and memory_system != null and not memory_system.has_formed_memory \
			and (telephony.handoff == null or not telephony.handoff.busy) \
			and GameState.entity_proximity() < 0.85 and not get_tree().paused


func _check_auto_call(delta: float) -> void:
	if not auto_call_ready():
		_auto_room_time = 0.0
		return
	_auto_room_time += delta
	if _auto_room_time >= config.auto_call_delay and telephony.ring(&"", true):
		auto_call_done = true
		session_log.add("call", "The phone rings (auto, after %d world shifts)" % GameState.world_shift_count)


func status() -> Dictionary:
	return {"backend": backend_name(), "director_url": director_url, "allow_director": allow_director,
		"lines_heard": lines_heard, "stage_active": stage.active_count() if stage else 0,
		"stage_queued": stage.queued_count() if stage else 0, "muted": muted.keys(),
		"backend_status": backend.status() if backend else {}}
