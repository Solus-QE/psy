class_name LlmPerceptionInterpreter
extends PerceptionInterpreter
## Asks the memory proxy (POST /v1/perception) to read a description of an
## experience. The game holds no key; the reply is untrusted and goes through
## PerceptionReading.sanitize().
##
## URL: PSY_PERCEPTION_URL, else the memory proxy's URL with /v1/perception
## (so a linked desktop build uses the hosted site, like memories do).

const ENV_URL := "PSY_PERCEPTION_URL"
const PATH := "/v1/perception"
const MAX_RESPONSE_BYTES := 65536

var url: String = ""
var timeout_seconds: float = 25.0


func _init(p_url: String = "") -> void:
	url = p_url if p_url != "" else default_url()


static func default_url() -> String:
	var env := OS.get_environment(ENV_URL)
	if env != "":
		return env
	return _sibling(LlmMemoryGenerator.default_url(), PATH)


## http://host:8765/v1/memory -> http://host:8765<path>
static func _sibling(memory_url: String, path: String) -> String:
	var i := memory_url.find("/v1/")
	return (memory_url.substr(0, i) if i != -1 else memory_url.rstrip("/")) + path


static func health_url() -> String:
	return _sibling(default_url(), "/health")


func name() -> String:
	return "AI reading"


func interpret(text: String, previous: Dictionary, host: Node) -> Dictionary:
	if not (url.begins_with("http://") or url.begins_with("https://")):
		return _fail("Proxy URL must start with http:// or https://")
	var desc := text.strip_edges().left(PerceptionReading.MAX_DESCRIPTION)
	if desc == "":
		return _fail("The description is empty.")
	if host == null or not host.is_inside_tree():
		return _fail("No host node to send the request from.")
	var body := {"description": desc}
	if previous.get("families") is Dictionary and not (previous.families as Dictionary).is_empty():
		body["previous"] = {"families": previous.families, "description": str(previous.get("text", "")).left(600)}
	var http := HTTPRequest.new()
	http.timeout = timeout_seconds
	http.body_size_limit = MAX_RESPONSE_BYTES
	http.process_mode = Node.PROCESS_MODE_ALWAYS
	host.add_child(http)
	var headers := PackedStringArray(["Content-Type: application/json"])
	headers.append_array(ServiceEndpoints.auth_headers())
	if http.request(url, headers, HTTPClient.METHOD_POST, JSON.stringify(body)) != OK:
		http.queue_free()
		return _fail("Could not start the request to %s." % url)
	var reply: Array = await http.request_completed
	http.queue_free()
	if int(reply[0]) != HTTPRequest.RESULT_SUCCESS:
		return _fail("Proxy unreachable at %s (%s)." % [url, LlmMemoryGenerator._result_name(int(reply[0]))])
	var parsed: Variant = JSON.parse_string((reply[3] as PackedByteArray).get_string_from_utf8())
	if not parsed is Dictionary:
		return _fail("Proxy returned HTTP %d with a non-JSON body." % int(reply[1]))
	var d: Dictionary = parsed
	if int(reply[1]) != 200 or not bool(d.get("ok", false)):
		return _fail("Proxy error (HTTP %d): %s" % [int(reply[1]), str(d.get("error", "unknown")).left(200)])
	if not d.get("reading") is Dictionary:
		return _fail("Proxy reply has no 'reading' object.")
	return {"ok": true, "raw": d.reading, "error": "", "source": "%s (%s)" % [name(), str(d.get("model", "?")).left(48)]}


## GET /health on the proxy, 2.5 s. Coroutine.
static func proxy_alive(host: Node) -> bool:
	if host == null or not host.is_inside_tree():
		return false
	var http := HTTPRequest.new()
	http.timeout = 2.5
	http.process_mode = Node.PROCESS_MODE_ALWAYS
	host.add_child(http)
	if http.request(health_url(), ServiceEndpoints.auth_headers()) != OK:
		http.queue_free()
		return false
	var reply: Array = await http.request_completed
	http.queue_free()
	return int(reply[0]) == HTTPRequest.RESULT_SUCCESS and int(reply[1]) == 200
