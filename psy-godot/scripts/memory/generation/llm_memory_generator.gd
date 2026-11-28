class_name LlmMemoryGenerator
extends MemoryGenerator
## Asks the local memory proxy (tools/memory_proxy/memory_proxy.py) to turn a
## description into a specification with an LLM.
##
## Security: the game never holds or sends an API key. The proxy owns the
## credentials (in its own environment) and talks to the provider. The proxy's
## reply is treated as untrusted data and validated by MemorySpecValidator
## before anything is built.

const DEFAULT_URL := "http://127.0.0.1:8765/v1/memory"
const ENV_URL := "PSY_MEMORY_PROXY_URL"
const MAX_DESCRIPTION := 4000
const MAX_RESPONSE_BYTES := 262144

var url: String = ""
var timeout_seconds: float = 150.0
var compact: bool = false


func _init(p_url: String = "") -> void:
	url = p_url if p_url != "" else default_url()


static func default_url() -> String:
	var env := OS.get_environment(ENV_URL)
	return env if env != "" else ServiceEndpoints.memory_url(DEFAULT_URL)


func name() -> String:
	return "LLM proxy"


func generate(description: String, host: Node) -> Dictionary:
	var fail := func(msg: String) -> Dictionary:
		return {"ok": false, "raw": {}, "error": msg, "source": name()}
	if not (url.begins_with("http://") or url.begins_with("https://")):
		return fail.call("Proxy URL must start with http:// or https://")
	if description.strip_edges() == "":
		return fail.call("The description is empty.")
	if host == null or not host.is_inside_tree():
		return fail.call("No host node to send the request from.")
	var http := HTTPRequest.new()
	http.timeout = timeout_seconds
	http.body_size_limit = MAX_RESPONSE_BYTES
	http.process_mode = Node.PROCESS_MODE_ALWAYS
	host.add_child(http)
	var body := JSON.stringify({"description": description.left(MAX_DESCRIPTION), "schema_version": MemorySchema.VERSION,
		"compact": compact})
	var headers := PackedStringArray(["Content-Type: application/json"])
	headers.append_array(ServiceEndpoints.auth_headers())
	var err := http.request(url, headers, HTTPClient.METHOD_POST, body)
	if err != OK:
		http.queue_free()
		return fail.call("Could not start the request to %s (error %d)." % [url, err])
	var reply: Array = await http.request_completed
	http.queue_free()
	var result: int = reply[0]
	var code: int = reply[1]
	var bytes: PackedByteArray = reply[3]
	if result != HTTPRequest.RESULT_SUCCESS:
		return fail.call("Proxy unreachable at %s (%s). Is tools/memory_proxy/memory_proxy.py running?" % [url, _result_name(result)])
	var parsed: Variant = JSON.parse_string(bytes.get_string_from_utf8())
	if not parsed is Dictionary:
		return fail.call("Proxy returned HTTP %d with a non-JSON body." % code)
	var d: Dictionary = parsed
	if code != 200 or not bool(d.get("ok", false)):
		return fail.call("Proxy error (HTTP %d): %s" % [code, str(d.get("error", "unknown")).left(300)])
	var spec: Variant = d.get("spec")
	if not spec is Dictionary:
		return fail.call("Proxy reply has no 'spec' object.")
	return {"ok": true, "raw": spec, "error": "", "source": "%s (%s)" % [name(), str(d.get("model", "?")).left(60)]}


static func _result_name(r: int) -> String:
	match r:
		HTTPRequest.RESULT_CANT_CONNECT: return "connection refused"
		HTTPRequest.RESULT_CANT_RESOLVE: return "cannot resolve host"
		HTTPRequest.RESULT_TIMEOUT: return "timed out"
		HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED: return "response too large"
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR: return "TLS error"
	return "result %d" % r
