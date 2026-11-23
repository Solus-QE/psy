class_name VoicePersona
extends RefCounted
## One voice character, loaded from data/voices/<id>.json. The voice director
## (tools/voice_director) reads the same files; the game uses them for
## subtitles, audio placement/effects, the placeholder voice and the offline
## fallback lines. Adding a voice = adding a JSON file.

const VOICES_DIR := "res://data/voices"
const PLACEMENTS := ["ear_left", "ear_right", "behind", "orbit", "distant", "phone"]
const BUSES := ["direct", "whisper", "distort", "background"]

var id: StringName
var display_name: String = ""
var color: Color = Color.WHITE
var persona_text: String = ""
var delivery_default: String = "speak"
## "ear_left" | "ear_right" | "behind" | "orbit" | "distant" | "anchor:<ClassName>"
var placement: String = "orbit"
var fallback_placement: String = "distant"
var pitch: float = 1.0
var volume_db: float = 0.0
var bus: String = "direct"
var synth: Dictionary = {}
var interests: Dictionary = {}
var fallback_lines: Dictionary = {}
var replies: Array = []
var phone: Dictionary = {}
var tts_voice: String = ""
var relationships: Dictionary = {}
## Milestone 5: scripted lines that reference earlier playthroughs, by
## recollection slot (memory, object, echo, said, own_line, arrived, left,
## count) with {title} {object} {said} {count} placeholders.
var history_lines: Dictionary = {}
## Milestone 7: what this voice adds to a forming memory (the Voice Council):
## {"style", "offers": [{"keywords", "object", "line"}], "strike_lines": [...]}
var council: Dictionary = {}


static func from_dict(d: Dictionary) -> VoicePersona:
	var id_text := str(d.get("id", ""))
	if id_text == "" or not id_text.is_valid_ascii_identifier():
		return null
	var p := VoicePersona.new()
	p.id = StringName(id_text)
	p.display_name = str(d.get("name", id_text.capitalize()))
	p.color = Color.from_string(str(d.get("color", "#ffffff")), Color.WHITE)
	p.persona_text = str(d.get("persona", ""))
	p.delivery_default = str(d.get("delivery_default", "speak"))
	var audio: Dictionary = d.get("audio", {}) if d.get("audio") is Dictionary else {}
	p.placement = str(audio.get("placement", "orbit"))
	p.fallback_placement = str(audio.get("fallback_placement", "distant"))
	p.pitch = clampf(float(audio.get("pitch", 1.0)), 0.5, 2.0)
	p.volume_db = clampf(float(audio.get("volume_db", 0.0)), -40.0, 12.0)
	p.bus = str(audio.get("bus", "direct"))
	if not p.bus in BUSES:
		p.bus = "direct"
	p.synth = audio.get("synth", {}) if audio.get("synth") is Dictionary else {}
	p.interests = d.get("interests", {}) if d.get("interests") is Dictionary else {}
	p.fallback_lines = d.get("fallback_lines", {}) if d.get("fallback_lines") is Dictionary else {}
	p.replies = d.get("replies", []) if d.get("replies") is Array else []
	p.phone = d.get("phone", {}) if d.get("phone") is Dictionary else {}
	p.relationships = d.get("relationships", {}) if d.get("relationships") is Dictionary else {}
	p.history_lines = d.get("history_lines", {}) if d.get("history_lines") is Dictionary else {}
	p.council = d.get("council", {}) if d.get("council") is Dictionary else {}
	var tts: Dictionary = d.get("tts", {}) if d.get("tts") is Dictionary else {}
	p.tts_voice = str(tts.get("voice", ""))
	return p


## Every persona in data/voices, keyed by id. Invalid files are skipped with a warning.
static func load_all(dir: String = VOICES_DIR) -> Dictionary:
	var out := {}
	for f in DirAccess.get_files_at(dir):
		if not f.ends_with(".json"):
			continue
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join(f)))
		var p: VoicePersona = from_dict(parsed) if parsed is Dictionary else null
		if p == null:
			push_warning("VoicePersona: skipping invalid %s" % f)
			continue
		out[p.id] = p
	return out


func interest(kind: String) -> float:
	return clampf(float(interests.get(kind, 0.15)), 0.0, 1.0)


func affinity(other: StringName) -> float:
	var rel: Variant = relationships.get(String(other))
	return float(rel.get("affinity", 0.0)) if rel is Dictionary else 0.0


func has_phone() -> bool:
	return not phone.is_empty()


## Name without a leading article, for use mid-sentence ("Shh, Tenant.").
func short_name() -> String:
	return display_name.trim_prefix("The ").trim_prefix("the ")
