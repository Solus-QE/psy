class_name TextUtil
extends RefCounted
## Text clean-up for everything the player reads or hears.

const _DASH := "(?:[—–‒―]|(?<!-)--(?!-))"

static var _after_stop: RegEx
static var _trail: RegEx
static var _mid: RegEx
static var _comma_punct: RegEx
static var _lead: RegEx
static var _spaces: RegEx


## No em/en dashes: a dash where speech breaks off becomes "...", one inside
## a sentence becomes a comma ("Go ahead, describe it"). Mirrors
## replace_dashes() in tools/voice_director/personas.py.
static func replace_dashes(s: String) -> String:
	if not (s.contains("—") or s.contains("–") or s.contains("‒") or s.contains("―") or s.contains("--")):
		return s
	if _trail == null:
		_after_stop = RegEx.create_from_string("([.!?])\\s*" + _DASH + "+\\s*")
		_trail = RegEx.create_from_string("\\s*" + _DASH + "+\\s*(?=<|$)")
		_mid = RegEx.create_from_string("\\s*" + _DASH + "+\\s*")
		_comma_punct = RegEx.create_from_string(",\\s*([,.!?;:])")
		_lead = RegEx.create_from_string("^\\s*,\\s*")
		_spaces = RegEx.create_from_string("[ \\t]{2,}")
	var t := _after_stop.sub(s, "$1 ", true)
	t = _trail.sub(t, "... ", true)
	t = _mid.sub(t, ", ", true)
	t = _comma_punct.sub(t, "$1", true)
	t = t.replace("..., ", "... ").replace("...,", "...")
	t = _lead.sub(t, "")
	return _spaces.sub(t, " ", true).strip_edges()


static var _email: RegEx
static var _phone: RegEx
static var _digits: RegEx


## Remove personal identifiers before text is stored (narrative history):
## e-mail addresses, telephone numbers and long digit runs (card, account or
## house numbers). The rest of the description is kept so it can be recalled.
static func scrub_private(s: String) -> String:
	if _email == null:
		_email = RegEx.create_from_string("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}")
		_phone = RegEx.create_from_string("(?:\\+?\\d[\\d\\s().-]{6,}\\d)")
		_digits = RegEx.create_from_string("\\d{5,}")
	var t := _email.sub(s, "[address]", true)
	t = _phone.sub(t, "[number]", true)
	t = _digits.sub(t, "[number]", true)
	return t.strip_edges()
