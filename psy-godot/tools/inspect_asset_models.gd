extends SceneTree
## Measures every .glb under res://assets/models and writes exact AABB,
## grounding offset, and candidate flat surface height for catalog generation.
##   godot --headless --path . --script res://tools/inspect_asset_models.gd

const ROOT_DIR := "res://assets/models"
const OUT_PATH := "/home/solus/.gemini/antigravity/brain/b3996f2d-6f11-46bd-8994-3e5f0470c415/scratch/raw_asset_metrics.json"


func _init() -> void:
	var files: PackedStringArray = []
	_walk(ROOT_DIR, files)
	files.sort()
	var results: Array = []
	for res_path in files:
		var ps := ResourceLoader.load(res_path) as PackedScene
		if ps == null:
			push_warning("inspect_asset_models: failed to load %s" % res_path)
			continue
		var inst := ps.instantiate()
		if inst == null:
			continue
		var info := _measure(res_path, inst)
		results.append(info)
		inst.free()
	var f := FileAccess.open(OUT_PATH, FileAccess.WRITE)
	if f == null:
		push_error("Cannot open %s" % OUT_PATH)
		quit(1)
		return
	f.store_string(JSON.stringify(results, "  ", false) + "\n")
	f.close()
	print("Inspected %d models -> %s" % [results.size(), OUT_PATH])
	quit(0)


static func _walk(dir_path: String, out: PackedStringArray) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	d.list_dir_begin()
	var name := d.get_next()
	while name != "":
		if not name.begins_with("."):
			var full := dir_path.path_join(name)
			if d.current_is_dir():
				_walk(full, out)
			elif name.to_lower().ends_with(".glb"):
				out.append(full)
		name = d.get_next()
	d.list_dir_end()


static func _measure(res_path: String, root: Node) -> Dictionary:
	var min_v := Vector3(INF, INF, INF)
	var max_v := Vector3(-INF, -INF, -INF)
	var mesh_count := 0
	var tri_count := 0
	var tex_mats := 0
	var untex_mats := 0
	var flat_y_counts: Dictionary = {}

	var stack: Array = [[root, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var n: Node = item[0]
		var xf: Transform3D = item[1]
		var my_xf := xf * (n as Node3D).transform if (n != root and n is Node3D) else xf
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh:
				mesh_count += 1
				var aabb := mi.mesh.get_aabb()
				for corner in 8:
					var p := my_xf * aabb.get_endpoint(corner)
					min_v = min_v.min(p)
					max_v = max_v.max(p)
				for si in mi.mesh.get_surface_count():
					var arrays := mi.mesh.surface_get_arrays(si)
					var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
					var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays.size() > Mesh.ARRAY_NORMAL else PackedVector3Array()
					var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays.size() > Mesh.ARRAY_INDEX else PackedInt32Array()
					tri_count += (idx.size() / 3) if not idx.is_empty() else (verts.size() / 3)
					if not norms.is_empty() and norms.size() == verts.size():
						var nxf := my_xf.basis
						for vi in verts.size():
							var wn := (nxf * norms[vi]).normalized()
							if wn.y > 0.88:
								var wy := (my_xf * verts[vi]).y
								var bucket := snappedf(wy, 0.02)
								flat_y_counts[bucket] = int(flat_y_counts.get(bucket, 0)) + 1
					var mat := mi.get_active_material(si)
					if mat is BaseMaterial3D and (mat as BaseMaterial3D).albedo_texture != null:
						tex_mats += 1
					else:
						untex_mats += 1
		for c in n.get_children():
			stack.append([c, my_xf])

	if min_v.x == INF:
		min_v = Vector3.ZERO
		max_v = Vector3.ONE
	var size := max_v - min_v
	var best_top := max_v.y
	var best_score := 0
	for k in flat_y_counts:
		var yk := float(k)
		if yk > min_v.y + size.y * 0.25 and int(flat_y_counts[k]) > best_score:
			best_score = int(flat_y_counts[k])
			best_top = yk
	return {
		"path": res_path,
		"min": [snappedf(min_v.x, 0.001), snappedf(min_v.y, 0.001), snappedf(min_v.z, 0.001)],
		"max": [snappedf(max_v.x, 0.001), snappedf(max_v.y, 0.001), snappedf(max_v.z, 0.001)],
		"size": [snappedf(size.x, 0.001), snappedf(size.y, 0.001), snappedf(size.z, 0.001)],
		"flat_top_y": snappedf(best_top - min_v.y, 0.001),
		"meshes": mesh_count,
		"tris": tri_count,
		"tex_mats": tex_mats,
		"untex_mats": untex_mats,
	}
