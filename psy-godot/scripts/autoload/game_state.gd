extends Node
## Centralised gameplay state (autoload "GameState").
##
## Pure state + rules. This script never touches scene nodes, materials or
## shaders. Rendering/FX layers (PerceptionDirector, worlds, UI) observe the
## signals below and translate state into visuals. Future systems (AI voices,
## telephony, generated memories) should drive the game through these methods
## rather than poking nodes directly.

signal phase_changed(phase: Phase)
signal world_changed(world_id: StringName, previous_id: StringName)
signal watch_activated
## Emitted when the eyes are fully closed and the blink is resolved.
signal blink_committed(blink_count: int, shifted_world: bool)
signal entity_distance_changed(distance: float)
signal entity_arrived
## Narrative text for subtitles (the game's own voice; AI voices have their own).
signal narration(text: String, duration: float)
## The player used an Interactable. Observers only (the AI voices react to it).
signal player_interacted(subject: String, text: String)
signal relic_attuned(agent_id: String, total_relics: int)
signal memory_core_collected(label: String, total_cores: int)
signal ending_resolved(outcome: StringName)
signal state_reset

enum Phase { AWAKENING, NORMAL, ALTERED, ENDING }

const WORLD_ROOM: StringName = &"room"
const WORLD_PLAINS: StringName = &"plains"
const CONFIG_PATH := "res://config/game_config.tres"

var config: GameConfig

var phase: Phase = Phase.AWAKENING
var current_world: StringName = WORLD_ROOM
## Order in which blinks cycle through worlds. Generated memories can be
## appended here later (see WorldManager.register_world()).
var world_cycle: Array[StringName] = [WORLD_ROOM, WORLD_PLAINS]

var watch_active: bool = false
var blink_count: int = 0
var world_shift_count: int = 0
var entity_distance: float = 0.0
## Desired perception intensity (0..1). The director smooths it for rendering.
var perception_target: float = 0.0
## Storm build-up in the plains (0..1).
var storm_progress: float = 0.0
var time_since_watch: float = 0.0
var time_in_ending: float = 0.0
## Set from MainMenu when entering Lucid Memory / Quick Imagine showcase mode.
var lucid_imagine_mode: bool = false
## Three-act confrontation state (reset per run).
var memory_cores_recovered: Array[String] = []
var plains_relics_attuned: Array[String] = []
var ending_outcome: StringName = &""


func _ready() -> void:
	config = load(CONFIG_PATH) as GameConfig
	if config == null:
		push_warning("GameState: %s missing, using defaults." % CONFIG_PATH)
		config = GameConfig.new()
	reset()


## Resets the playthrough. Persistent memories (MemoryStore) are NOT cleared.
func reset() -> void:
	phase = Phase.AWAKENING
	current_world = WORLD_ROOM
	watch_active = false
	blink_count = 0
	world_shift_count = 0
	entity_distance = config.entity_start_distance
	perception_target = 0.0
	storm_progress = 0.0
	time_since_watch = 0.0
	time_in_ending = 0.0
	memory_cores_recovered.clear()
	plains_relics_attuned.clear()
	ending_outcome = &""
	world_cycle = [WORLD_ROOM, WORLD_PLAINS]
	state_reset.emit()


func _exit_tree() -> void:
	ProcAudio.clear_cache()
	MatLib.clear_cache()
	MemoryMaterials.clear_cache()
	HeuristicMemoryGenerator.clear_cache()
	VoiceSynth.clear_cache()
	SoundLibrary.clear_cache()
	VoiceStage.recent_streams.clear()
	UiStyle.clear_cache()


func _process(delta: float) -> void:
	match phase:
		Phase.ALTERED:
			time_since_watch += delta
			_recompute_perception()
			if current_world == WORLD_PLAINS:
				storm_progress = minf(1.0, storm_progress + config.storm_per_second_in_plains * delta)
		Phase.ENDING:
			time_since_watch += delta
			time_in_ending += delta
			perception_target = 1.0
			storm_progress = minf(1.0, storm_progress + 0.1 * delta)


func _recompute_perception() -> void:
	var t := clampf(time_since_watch / maxf(config.watch_onset_duration, 0.01), 0.0, 1.0)
	var onset := config.watch_onset_target * smoothstep(0.0, 1.0, t)
	var from_blinks := world_shift_count * config.perception_per_blink
	var creep_time := maxf(0.0, time_since_watch - config.watch_onset_duration)
	var creep := minf(creep_time * config.perception_creep_per_second, config.perception_creep_max)
	perception_target = minf(onset + from_blinks + creep, config.perception_max_before_ending)


# --- Phase transitions ------------------------------------------------------

func finish_waking() -> void:
	if phase == Phase.AWAKENING:
		_set_phase(Phase.NORMAL)


## Called by the wristwatch once it has been wound. Returns false if already active.
func activate_watch() -> bool:
	if watch_active or phase == Phase.ENDING:
		return false
	watch_active = true
	time_since_watch = 0.0
	_set_phase(Phase.ALTERED)
	watch_activated.emit()
	return true


func is_altered() -> bool:
	return phase == Phase.ALTERED


func is_ending() -> bool:
	return phase == Phase.ENDING


func can_shift_worlds() -> bool:
	if phase == Phase.AWAKENING or phase == Phase.ENDING:
		return false
	return watch_active or not config.require_watch_for_world_shift


## Number of world-shifting blinks left before the entity arrives.
func blinks_remaining() -> int:
	var span := entity_distance - config.entity_arrival_distance
	return maxi(0, ceili(span / maxf(config.entity_approach_per_blink, 0.001)))


## Proximity of the entity, 0 = start distance, 1 = arrived.
func entity_proximity() -> float:
	var span := maxf(config.entity_start_distance - config.entity_arrival_distance, 0.001)
	return clampf(1.0 - (entity_distance - config.entity_arrival_distance) / span, 0.0, 1.0)


# --- Blink ------------------------------------------------------------------

## Resolve a blink while the eyes are closed. Returns the world the player
## will see when the eyes open.
func commit_blink() -> StringName:
	blink_count += 1
	var shifted := false
	if can_shift_worlds():
		shifted = true
		world_shift_count += 1
		entity_distance = maxf(config.entity_arrival_distance, entity_distance - config.entity_approach_per_blink)
		storm_progress = minf(1.0, storm_progress + config.storm_per_blink)
		entity_distance_changed.emit(entity_distance)
		if entity_distance <= config.entity_arrival_distance + 0.0001:
			_enter_ending()
		else:
			_set_world(_next_world())
	blink_committed.emit(blink_count, shifted)
	return current_world


func _next_world() -> StringName:
	var idx := world_cycle.find(current_world)
	return world_cycle[(idx + 1) % world_cycle.size()]


func _enter_ending() -> void:
	time_in_ending = 0.0
	perception_target = 1.0
	_set_phase(Phase.ENDING)
	_set_world(WORLD_PLAINS)
	entity_arrived.emit()


## The world on the "room" side of the blink loop. Normally the Victorian
## room; while a generated memory is active it takes the room's place, so
## blinking goes memory <-> plains until the memory collapses.
func room_side_world() -> StringName:
	return world_cycle[0]


func set_room_side_world(world_id: StringName) -> void:
	world_cycle[0] = world_id


func is_memory_world(world_id: StringName) -> bool:
	return world_id != WORLD_ROOM and world_id != WORLD_PLAINS


## Public entry point for non-blink transitions (e.g. a generated memory).
func request_world(world_id: StringName) -> void:
	if phase == Phase.ENDING and world_id != WORLD_PLAINS:
		return
	_set_world(world_id)


func _set_world(world_id: StringName) -> void:
	if world_id == current_world:
		return
	var previous := current_world
	current_world = world_id
	world_changed.emit(world_id, previous)


func _set_phase(p: Phase) -> void:
	if p == phase:
		return
	phase = p
	phase_changed.emit(p)


# --- Narrative --------------------------------------------------------------

func narrate(text: String, duration: float = 4.0) -> void:
	# Covers LLM-written memory text (titles, interaction messages) too.
	narration.emit(TextUtil.replace_dashes(text), duration)


func notify_interaction(subject: String, text: String = "") -> void:
	if subject == "memory_core":
		record_memory_core(text)
	player_interacted.emit(subject, text)


func record_memory_core(label: String) -> void:
	var clean := label.strip_edges()
	if clean == "":
		clean = "Memory Core"
	if not clean in memory_cores_recovered:
		memory_cores_recovered.append(clean)
		memory_core_collected.emit(clean, memory_cores_recovered.size())


func attune_plains_relic(agent_id: String) -> bool:
	var clean := agent_id.strip_edges().to_lower()
	if clean == "" or clean in plains_relics_attuned:
		return false
	plains_relics_attuned.append(clean)
	relic_attuned.emit(clean, plains_relics_attuned.size())
	return true


func resolve_ending(outcome: StringName) -> void:
	if ending_outcome != &"":
		return
	ending_outcome = outcome
	if phase != Phase.ENDING:
		time_in_ending = 0.0
		perception_target = 1.0
		_set_phase(Phase.ENDING)
	MemoryStore.record_event("ending_resolved", {
		"outcome": String(outcome),
		"relics": plains_relics_attuned.size(),
		"cores": memory_cores_recovered.size(),
	})
	MemoryStore.narrative("playthrough_ended", {
		"outcome": String(outcome),
		"relics": plains_relics_attuned.size(),
		"cores": memory_cores_recovered.size(),
	})
	ending_resolved.emit(outcome)


# --- Development helpers ----------------------------------------------------

func debug_force_ending() -> void:
	if phase == Phase.ENDING:
		return
	watch_active = true
	entity_distance = config.entity_arrival_distance
	entity_distance_changed.emit(entity_distance)
	_enter_ending()
