class_name PerceptionInterpreter
extends RefCounted
## Turns a description of a perceptual experience into a raw reading
## ({families, phrases, summary}); PerceptionReading.sanitize() validates it.
## Same shape as MemoryGenerator: interpret() may await.


func name() -> String:
	return "interpreter"


## -> {"ok": bool, "raw": Dictionary, "error": String, "source": String}
## `previous` is the reading being refined ({} for a fresh description).
func interpret(_text: String, _previous: Dictionary, _host: Node) -> Dictionary:
	return _fail("not implemented")


func _fail(msg: String) -> Dictionary:
	return {"ok": false, "raw": {}, "error": msg, "source": name()}
