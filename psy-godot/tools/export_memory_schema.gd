extends SceneTree
## Regenerates schemas/memory_scene.schema.json from MemorySchema (the
## authoritative definition) so the LLM proxy and the game never disagree.
##   godot --headless --path . --script res://tools/export_memory_schema.gd

const OUT := "res://schemas/memory_scene.schema.json"


func _init() -> void:
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	if f == null:
		push_error("Cannot write %s" % OUT)
		quit(1)
		return
	f.store_string(JSON.stringify(MemorySchema.to_json_schema(), "  ", false) + "\n")
	f.close()
	print("Wrote ", ProjectSettings.globalize_path(OUT))
	quit(0)
