class_name NarrativeRecall
extends RefCounted
## What each voice is allowed to remember this session: a small, relevant
## selection of earlier events instead of the whole history.
##
##   build(history, stage, personas, session_id, offered) -> {
##     stage, stage_name, awareness, reference_chance, sessions, playthroughs,
##     shared:   [fact]                     a few facts every voice knows
##     patterns: [fact]                     repeated behaviour (later stages)
##     per_agent: {agent id: [item]}        each voice's own recollections
##   }
##   item = {id, text, slot, values}
##     text    one sentence for the LLM prompt ("On the telephone they described...")
##     slot    memory | object | echo | said | own_line | arrived | left | count | trace
##     values  {title, object, said, count}, short, for scripted lines
##
## The records are the same for everyone; who remembers what differs. Each
## record is scored per voice by salience, the persona's interest in the
## matching event kind, recency, and a stable per-voice/per-session rotation,
## and is down-weighted if it was offered to that voice in a recent session
## (`offered`, kept in the voice's MemoryStore namespace). A voice also
## remembers its own earlier lines to the player, and no one else's.

const MAX_TEXT := 160
const OFFERED_PENALTY := 0.35
## Narrative kind -> the voice event kind whose persona interest applies.
const INTEREST_KIND := {
	"memory_formed": "memory_formed", "phone_description": "player_said", "memory_interaction": "interaction",
	"echo_noticed": "memory_entered", "playthrough_ended": "entity_arrived", "memory_collapsed": "memory_left",
	"voice_line": "player_said", "room_trace": "interaction", "entity_encounter": "entity_approach",
}


static func build(history: NarrativeHistory, stage: NarrativeStage, personas: Dictionary, current_session: String,
		offered: Dictionary = {}) -> Dictionary:
	var out := {
		"stage": 0, "stage_name": "", "awareness": 0.0, "reference_chance": 0.0,
		"sessions": 0, "playthroughs": 0, "shared": [], "patterns": [], "per_agent": {},
	}
	if history == null or stage == null:
		return out
	out.stage_name = stage.id
	out.sessions = history.counter("sessions_started")
	out.playthroughs = history.counter("playthroughs_completed")
	out.reference_chance = stage.voice_reference_chance
	var past := history.before_session(current_session)
	if past.is_empty() or stage.voice_recall_items <= 0:
		return out
	var items := candidates(past)
	if items.is_empty():
		return out
	out.awareness = clampf(stage.voice_reference_chance * 2.0, 0.0, 1.0)
	# Shared: the most salient, recent facts (memories and descriptions first).
	var shared := items.filter(func(i: Dictionary) -> bool: return i.agent == "" and i.slot in ["memory", "said", "echo", "arrived"])
	shared.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.base > b.base)
	for i: Dictionary in shared.slice(0, 3):
		out.shared.append(i.text)
	if stage.patterns_enabled:
		for p: Dictionary in history.patterns().slice(0, 2):
			out.patterns.append(str(p.text).left(MAX_TEXT))
	for aid: Variant in personas:
		var persona: VoicePersona = personas[aid]
		var seen: Array = offered.get(String(aid), [])
		var scored: Array = []
		for i: Dictionary in items:
			if i.agent != "" and i.agent != String(aid):
				continue # someone else's line
			var interest := persona.interest(INTEREST_KIND.get(i.kind, "custom")) if persona else 0.5
			var rot := 0.6 + 0.8 * _unit(hash("%s|%s|%s" % [aid, i.id, current_session]))
			var s: float = i.base * (0.35 + interest) * rot
			if i.id in seen:
				s *= OFFERED_PENALTY
			scored.append([s, i])
		scored.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
		var picked: Array = []
		var slots := {}
		for e: Array in scored:
			if picked.size() >= stage.voice_recall_items:
				break
			var it: Dictionary = e[1]
			# Variety: at most one of each kind of recollection per voice.
			if slots.has(it.slot):
				continue
			slots[it.slot] = true
			picked.append({"id": it.id, "text": it.text, "slot": it.slot, "values": it.values})
		out.per_agent[String(aid)] = picked
	return out


## Every record that can become a recollection, newest first, with a base score.
static func candidates(records: Array) -> Array:
	var out: Array = []
	var age := 0
	var titles := {}
	for r: Dictionary in records:
		if r.kind == "memory_formed":
			titles[r.id] = str(r.data.get("title", ""))
	var seen_end := false
	for k in range(records.size() - 1, -1, -1):
		var r: Dictionary = records[k]
		var d: Dictionary = r.data
		var item := {}
		match String(r.kind):
			"memory_formed":
				if str(d.get("reconstructed_from", "")) != "":
					continue
				var title := str(d.get("title", ""))
				var frag := _top_object(d.get("fragments", []))
				var text := "They once walked through a memory of their own, \"%s\"" % title.left(70)
				if frag != "":
					text += ", where there was a %s" % frag
				item = {"slot": "memory", "text": text + ".", "values": {"title": speakable_title(title), "object": frag}}
			"phone_description":
				var said := str(d.get("text", "")).strip_edges()
				if said == "":
					continue
				item = {"slot": "said", "text": "On the telephone they described: \"%s\"." % said.left(110),
					"values": {"said": _clause(said)}}
			"memory_interaction":
				var label := str(d.get("label", ""))
				if label == "":
					continue
				item = {"slot": "object", "text": "In \"%s\" they %s the %s." % [str(d.get("title", "")).left(60),
					"took" if d.get("action") == "pick_up" else "touched", label],
					"values": {"object": label, "title": speakable_title(str(d.get("title", "")))}}
			"echo_noticed":
				item = {"slot": "echo", "text": "They found the %s again inside \"%s\". It had come with them from \"%s\"." % [
					str(d.get("label", "")), str(d.get("title", "")).left(50), str(d.get("source_title", "")).left(50)],
					"values": {"object": str(d.get("label", "")), "title": speakable_title(str(d.get("source_title", "")))}}
			"playthrough_ended":
				var outcome := str(d.get("outcome", ""))
				if outcome == "entity_arrived":
					item = {"slot": "arrived", "text": "The figure reached them after %d blinks." % int(d.get("blinks", 0)),
						"values": {"count": str(int(d.get("blinks", 0)))}}
				elif not seen_end and bool(d.get("meaningful", false)):
					seen_end = true
					item = {"slot": "count", "text": "Last time they %s after %d blinks." % [
						"left" if outcome in ["quit", "interrupted"] else "started over", int(d.get("blinks", 0))],
						"values": {"count": str(int(d.get("blinks", 0)))}}
				else:
					continue
			"memory_collapsed":
				if d.get("reason") != "collapsed":
					continue
				var t := titles.get(str(d.get("memory_record", "")), "") as String
				if t == "":
					continue
				item = {"slot": "left", "text": "\"%s\" fell apart around them." % t.left(70), "values": {"title": speakable_title(t)}}
			"voice_line":
				var line := str(d.get("text", ""))
				if line == "":
					continue
				item = {"slot": "own_line", "text": "You once told them: \"%s\"" % line.left(120),
					"values": {"said": _clause(line)}, "agent": str(d.get("agent", ""))}
			"room_trace":
				# Prompt-only ("trace" has no scripted lines): what got into the
				# bedroom is not something the player touched.
				var where := str(d.get("title", "")).left(60)
				var what := str(d.get("label", ""))
				var text := ""
				match str(d.get("type", "")):
					"object", "text": text = "A %s from \"%s\" turned up in their bedroom." % [what, where]
					"painting": text = "The painting in their bedroom took on the sky of \"%s\"." % where
					"sound": text = "The %s of \"%s\" was heard in their bedroom." % [what, where]
				if text == "":
					continue
				item = {"slot": "trace", "text": text, "values": {"object": what, "title": speakable_title(where)}}
			_:
				continue
		item["id"] = r.id
		item["kind"] = r.kind
		item["text"] = TextUtil.replace_dashes(str(item.text)).left(MAX_TEXT)
		if not item.has("agent"):
			item["agent"] = ""
		item["base"] = float(r.salience) * pow(0.88, age)
		age += 1
		out.append(item)
	return out


## A title that can be said aloud in a scripted line. Generated titles are
## sometimes just the start of the description ("I remember wandering
## through..."): those become "the cathedral" (the place word in it) or
## "that place".
static func speakable_title(title: String) -> String:
	var t := title.strip_edges().trim_suffix("...").strip_edges()
	var lower := t.to_lower()
	var described := t.length() > 42 or lower.begins_with("i ") or lower.begins_with("we ") or lower.begins_with("my ") \
			or lower.begins_with("there ") or lower.begins_with("it ")
	if not described:
		return t
	var places: Dictionary = MemorySchema.ALIASES.layout
	for w in lower.replace(",", " ").replace(".", " ").split(" ", false):
		if places.has(w) or w in MemorySchema.LAYOUTS:
			return "the " + w
	return "that place"


static func _top_object(fragments: Variant) -> String:
	if fragments is Array:
		for f: Variant in fragments:
			if f is Dictionary and f.get("type") == "object":
				return str(f.get("label", ""))
	return ""


const LEADS := ["i remember being ", "i remember ", "i dreamed of ", "i dreamt of ", "i imagine ", "i imagined ",
	"i was in ", "i was at ", "i was ", "there was ", "there were ", "it was ", "it's ", "i see ", "i saw "]


## The first clause of something said, short enough to be repeated aloud and
## turned toward the listener: "I remember wandering through my garden" ->
## "wandering through your garden".
static func _clause(s: String) -> String:
	var t := s.strip_edges().replace("\n", " ")
	for lead: String in LEADS:
		if t.to_lower().begins_with(lead):
			t = t.substr(lead.length())
			break
	t = (" " + t + " ").replace(" my ", " your ").replace(" me ", " you ").replace(" I ", " you ").replace(" I'm ", " you're ").strip_edges()
	for sep in [".", "!", "?", ";", ","]:
		var i := t.find(sep)
		if i > 12:
			t = t.left(i)
	if t.length() > 60:
		var cut := t.left(60).rfind(" ")
		t = t.left(cut if cut > 20 else 60)
	return t.strip_edges().trim_suffix(",")


static func _unit(h: int) -> float:
	return float(absi(h) % 10007) / 10007.0
