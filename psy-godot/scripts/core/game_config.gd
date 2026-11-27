class_name GameConfig
extends Resource
## Designer-facing tunables. Edit res://config/game_config.tres in the inspector.
## Gameplay code reads these through GameState.config; nothing else hard-codes them.

@export_group("Entity")
## Distance (metres) between the player and the entity after the first world shift.
@export var entity_start_distance: float = 150.0
## How far the entity advances on every blink that shifts worlds.
@export var entity_approach_per_blink: float = 15.0
## When the distance reaches this value, the ending begins.
@export var entity_arrival_distance: float = 5.0

@export_group("Blink")
@export var blink_close_time: float = 0.11
@export var blink_hold_time: float = 0.07
@export var blink_open_time: float = 0.2
@export var blink_cooldown: float = 0.15
## When true, blinks before the watch has been wound are purely cosmetic.
@export var require_watch_for_world_shift: bool = true

@export_group("Waking")
@export var wake_up_duration: float = 3.5

@export_group("Perception")
## Distortion intensity reached at the end of the watch onset (0..1). Keep it subtle.
@export var watch_onset_target: float = 0.35
## Seconds for the onset to reach watch_onset_target.
@export var watch_onset_duration: float = 18.0
## Extra intensity added by every world-shifting blink.
@export var perception_per_blink: float = 0.035
## Ceiling for intensity before the ending (the ending always drives it to 1).
@export var perception_max_before_ending: float = 0.75
## After the onset the perception keeps creeping up on its own (per second),
## so the room escalates even if the player never blinks...
@export var perception_creep_per_second: float = 0.0015
## ...up to this much extra intensity.
@export var perception_creep_max: float = 0.25

@export_group("Storm")
@export var storm_per_blink: float = 0.08
@export var storm_per_second_in_plains: float = 0.004

@export_group("Debug")
## Initial visibility of the F3 debug overlay (debug builds only).
@export var debug_overlay_visible: bool = false
