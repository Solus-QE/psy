class_name VoiceUtterance
extends RefCounted
## One spoken line, from the voice director or the offline backend.

var id: String = ""
var agent: StringName
var speaker_name: String = ""
var color: Color = Color.WHITE
## Text for TTS (may contain vocal tags such as <laugh>).
var text: String = ""
## Text for subtitles (tags removed).
var subtitle: String = ""
## "player", "all" or a voice id.
var to: String = "all"
var to_name: String = ""
## speak | whisper | mumble | breathy | murmur
var delivery: String = "speak"
var conversation_id: String = ""
var topic: String = ""
## "fg" | "bg" | "phone"
var priority: String = "fg"
## "flash" | "lite" (which TTS model the director used)
var tier: String = "lite"
## Where the line came from: llm:<model>, mock, offline, relay...
var source: String = ""
## Director audio state when received: pending | ready | none | error
var audio_status: String = "none"
var tts_model: String = ""
var via: String = ""
var call_id: String = ""
var received_msec: int = 0

const _TAG := "<[a-zA-Z \\-]{1,24}>"
static var _tag_re: RegEx


static func strip_tags(s: String) -> String:
	if _tag_re == null:
		_tag_re = RegEx.create_from_string(_TAG)
	var out := _tag_re.sub(s, " ", true)
	while out.contains("  "):
		out = out.replace("  ", " ")
	return out.strip_edges()


static func from_dict(d: Dictionary) -> VoiceUtterance:
	var u := VoiceUtterance.new()
	u.id = str(d.get("id", ""))
	u.agent = StringName(str(d.get("agent", "")))
	u.speaker_name = str(d.get("name", String(u.agent).capitalize()))
	u.color = Color.from_string(str(d.get("color", "#ffffff")), Color.WHITE)
	u.text = TextUtil.replace_dashes(str(d.get("text", "")).left(600))
	u.subtitle = TextUtil.replace_dashes(str(d.get("subtitle", "")).left(600))
	if u.subtitle == "":
		u.subtitle = strip_tags(u.text)
	u.to = str(d.get("to", "all"))
	u.to_name = str(d.get("to_name", u.to))
	u.delivery = str(d.get("delivery", "speak"))
	u.conversation_id = str(d.get("conversation_id", ""))
	u.topic = str(d.get("topic", ""))
	u.priority = str(d.get("priority", "fg"))
	u.tier = str(d.get("tier", "lite"))
	u.source = str(d.get("source", ""))
	# Lines from the director always say; if not, ask for audio rather than assume none.
	u.audio_status = str(d.get("audio", "pending"))
	u.tts_model = str(d.get("tts_model", ""))
	u.via = str(d.get("via", ""))
	u.call_id = str(d.get("call_id", ""))
	u.received_msec = Time.get_ticks_msec()
	return u


func to_dict() -> Dictionary:
	return {"id": id, "agent": String(agent), "name": speaker_name, "text": text, "subtitle": subtitle,
		"to": to, "delivery": delivery, "conversation_id": conversation_id, "topic": topic,
		"priority": priority, "tier": tier, "source": source, "audio": audio_status, "via": via}


func is_to_player() -> bool:
	return to == "player"


func is_background() -> bool:
	return priority == "bg"


func is_phone() -> bool:
	return priority == "phone"


## Seconds a subtitle should stay up / a placeholder line should last.
func reading_time() -> float:
	return clampf(subtitle.length() / 14.0 + 1.0, 1.8, 12.0)
