class_name MemoryGenerator
extends RefCounted
## Natural language -> raw (unvalidated) memory scene specification.
##
## Implementations return a Dictionary:
##   {"ok": bool, "raw": Dictionary or String (the candidate spec),
##    "error": String, "source": String}
## `raw` is untrusted: callers always pass it through MemorySpecValidator
## (MemorySystem.load_spec does). Generators never build nodes or run code.
##
## generate() is a coroutine; call it with `await`. `host` is a Node in the
## tree that asynchronous generators can attach helpers to (HTTPRequest).


func generate(_description: String, _host: Node) -> Dictionary:
	return {"ok": false, "raw": {}, "error": "MemoryGenerator.generate() not implemented", "source": "none"}


func name() -> String:
	return "generator"
