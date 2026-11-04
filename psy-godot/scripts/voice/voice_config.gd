class_name VoiceConfig
extends Resource
## Tunables for the AI voice system (config/voice_config.tres).

@export var enabled: bool = true

@export_group("Voice director")
## Local voice director (tools/voice_director). Overridden by the
## PSY_VOICE_DIRECTOR_URL environment variable or --voice-url=.
@export var director_url: String = "http://127.0.0.1:8766"
## Seconds between connection attempts while offline (a cheap local /health GET).
@export var probe_interval: float = 20.0
@export var request_timeout: float = 6.0
## Long-poll wait. The director answers as soon as a line exists.
@export var stream_wait: float = 15.0
## Consecutive request failures before falling back to the offline voices.
@export var max_failures: int = 3

@export_group("Audio")
@export var master_volume_db: float = 0.0
@export var background_volume_db: float = -9.0
@export var phone_volume_db: float = -1.0
## Stream TTS audio while it is being generated (falls back to whole files).
@export var use_streaming_audio: bool = true
## Seconds to wait for TTS before playing the placeholder voice instead.
@export var audio_wait_limit: float = 7.0
@export var max_foreground: int = 1
## A second foreground voice may start once the current line is this far through.
@export_range(0.0, 1.0) var overlap_after: float = 0.7
@export var max_background: int = 2
@export var queue_limit: int = 8
## Distortion and reverb grow with the perception intensity.
@export var distortion_follows_perception: bool = true

@export_group("Subtitles")
@export var subtitles_enabled: bool = true
@export var subtitle_background_lines: bool = true

@export_group("Events")
@export var world_shift_throttle: float = 20.0
@export var interaction_throttle: float = 12.0
## Seconds of quiet (while the watch is active) before an idle event.
@export var idle_after: float = 75.0
@export var max_idle_events: int = 6

@export_group("Offline voices")
@export var offline_turn_gap: float = 1.2
@export var offline_max_turns: int = 4

@export_group("Phone call")
@export var auto_call_enabled: bool = true
## World-shifting blinks before the phone may ring (once per session).
@export var auto_call_after_shifts: int = 3
@export var auto_call_delay: float = 6.0
@export var ring_timeout: float = 25.0

@export_group("Real telephone (Milestone 3B)")
## Offer to ring the player's own phone when the voice director has telephony
## configured (VOICE_PHONE_PROVIDER=twilio or sim). The player always chooses,
## enters a number and confirms each call; nothing is stored.
@export var real_phone_enabled: bool = true
## Seconds between call-state polls (backup for the long-poll stream).
@export var phone_status_poll: float = 2.0
## Seconds the consent screen stays up before the call is let go.
@export var consent_timeout: float = 120.0
## Longest blackout after the call while the memory is being written.
@export var blackout_max_hold: float = 8.0
