class_name NarrativeRecorder
extends Node
## Records significant moments into the narrative history (MemoryStore) from
## scene-level signals that the autoload cannot reach: the telephone (answered,
## let ring, a real call agreed to) and memory deterioration crossing its
## bands. Read-only towards the game: it listens and records, nothing else.
## (Memories, interactions and echoes are recorded by MemorySystem; sessions,
## playthroughs, the watch and the entity by MemoryStore; descriptions by the
## telephone's single delivery path; voice lines by VoiceSystem.)

const DECAY_BANDS := [0.3, 0.6, 0.85]

@export var memory_system: MemorySystem
@export var telephony: InGameTelephonyBridge

var _band: int = 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if telephony:
		telephony.answered.connect(func() -> void: _decision("answered"))
		telephony.missed.connect(func() -> void: _decision("let_ring"))
		telephony.call_started.connect(func(kind: String) -> void:
			if kind == "telephone":
				_decision("real_phone"))
	if memory_system:
		memory_system.memory_loaded.connect(_on_memory_loaded)


func _decision(what: String) -> void:
	MemoryStore.narrative("phone_decision", {"decision": what, "agent": String(telephony.agent) if telephony else ""})


func _on_memory_loaded(world: MemoryWorld) -> void:
	_band = 0
	if world.instability and not world.instability.level_changed.is_connected(_on_level):
		world.instability.level_changed.connect(_on_level.bind(world))


func _on_level(level: float, world: MemoryWorld) -> void:
	if memory_system == null or memory_system.current != world:
		return
	var band := 0
	for i in DECAY_BANDS.size():
		if level >= DECAY_BANDS[i]:
			band = i + 1
	if band <= _band:
		return
	_band = band
	MemoryStore.narrative("memory_deteriorated", {"memory_record": memory_system.current_record_id,
		"title": world.spec.title(), "level": snappedf(level, 0.01),
		"stage": world.instability.stage_name() if world.instability else ""})
