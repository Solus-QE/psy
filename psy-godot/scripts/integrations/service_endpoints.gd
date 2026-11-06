class_name ServiceEndpoints
extends RefCounted
## Where the AI services are, and how to authenticate to them.
##
##   editor / tests        the local services (127.0.0.1), as configured; unchanged
##   exported desktop      once linked (pause menu -> Connect), the hosted site:
##                         https://secret.cesure.xyz/dapi/... with the player's own
##                         token (Authorization: Bearer). Not linked: the local
##                         services if they run, otherwise the offline voices.
##
## The game never holds an API key. The link token only identifies the player to
## the site; it is stored in user://link.cfg and never logged.

const SITE := "https://secret.cesure.xyz"
const ENV_SITE := "PSY_SITE"
const LINK_PATH := "user://link.cfg"


## An exported desktop build (not the editor binary, which runs the tests).
static func is_desktop_release() -> bool:
	return not OS.has_feature("editor")


static func site() -> String:
	var s := OS.get_environment(ENV_SITE)
	return (s if s != "" else SITE).rstrip("/")


## "desktop" when linked to the hosted site, "" for the local services.
static func remote_mode() -> String:
	if is_desktop_release() and token() != "":
		return "desktop"
	return ""


static func voice_url(local_default: String) -> String:
	return site() + "/dapi/voice" if remote_mode() == "desktop" else local_default


static func memory_url(local_default: String) -> String:
	return site() + "/dapi/memory/v1/memory" if remote_mode() == "desktop" else local_default


## Extra request headers (the desktop link token).
static func auth_headers() -> PackedStringArray:
	if remote_mode() == "desktop":
		return PackedStringArray(["Authorization: Bearer " + token()])
	return PackedStringArray()


# --- Desktop link -------------------------------------------------------------------------

static func _load() -> ConfigFile:
	var cf := ConfigFile.new()
	cf.load(LINK_PATH)
	return cf


static func token() -> String:
	return str(_load().get_value("link", "token", ""))


static func linked_email() -> String:
	return str(_load().get_value("link", "email", ""))


static func save_link(p_token: String, email: String) -> void:
	var cf := ConfigFile.new()
	cf.set_value("link", "token", p_token)
	cf.set_value("link", "email", email)
	cf.set_value("link", "site", site())
	cf.save(LINK_PATH)


static func clear_link() -> void:
	if FileAccess.file_exists(LINK_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(LINK_PATH))


## A random code for the browser sign-in (hex, 24 chars).
static func new_link_code() -> String:
	return Crypto.new().generate_random_bytes(12).hex_encode()
