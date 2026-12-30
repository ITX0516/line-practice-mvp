extends SceneTree
## Builds the compact track visual pack (meshopt-simplified meshes + downscaled PNG textures)
## from the user's own Assetto Corsa track install, for phone and desktop.
## Usage (desktop, AC installed):
##   godot --headless --path . -s tools/export_spa_visual.gd -- --track=<AC spa folder> --out=res://track_data/spa_visual [--ratio=0.38] [--tex=256]
## Output: manifest.cfg + mesh/mNNN.bin (LPM1) + tex/tNNN.bin (PNG bytes).

const Inventory := preload("res://tools/bundle_inventory.gd")

func _initialize() -> void:
	quit(_run())

func _run() -> int:
	var ac_track := "D:/steam/steamapps/common/assettocorsa/content/tracks/spa"
	var out_dir := "res://track_data/spa_visual"
	# Quality tiers:
	#   lite: near-track surfaces full detail, far props simplified, road textures 1024 / rest 512
	#   perf: complete geometry (no drops, no simplification), textures 256 (road 512)
	#   full: complete geometry, original textures (no resizing)
	var mode := "lite"
	var ratio := 0.2
	var max_tex := 512
	var big_tex := 1024
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--track="):
			ac_track = a.substr(8)
		elif a.begins_with("--out="):
			out_dir = a.substr(6)
		elif a.begins_with("--mode="):
			mode = a.substr(7)
		elif a.begins_with("--ratio="):
			ratio = float(a.substr(8))
		elif a.begins_with("--tex="):
			max_tex = int(a.substr(6))
		elif a.begins_with("--bigtex="):
			big_tex = int(a.substr(9))
	var keep_all := false
	if mode == "perf":
		ratio = 1.0
		max_tex = 256
		big_tex = 512
		keep_all = true
		if out_dir == "res://track_data/spa_visual":
			out_dir = "res://track_data/spa_visual_perf"
	elif mode == "full":
		ratio = 1.0
		max_tex = 0
		big_tex = 0
		keep_all = true
		if out_dir == "res://track_data/spa_visual":
			out_dir = "res://track_data/spa_visual_full"
	var abs_out := ProjectSettings.globalize_path(out_dir)
	DirAccess.make_dir_recursive_absolute(abs_out.path_join("mesh"))
	DirAccess.make_dir_recursive_absolute(abs_out.path_join("tex"))
	var bridge = ClassDB.instantiate("RustyACCar")
	root.add_child(bridge)
	var err := str(bridge.load_track(ac_track, ""))
	if err != "":
		print("ERR load_track: ", err)
		return 1
	var holder := Node3D.new()
	root.add_child(holder)
	var t0 := Time.get_ticks_msec()
	bridge.build_track_kn5_visual(holder)
	print("EXPORT imported %d nodes in %d ms" % [holder.get_child_count(), Time.get_ticks_msec() - t0])
	var manifest := ConfigFile.new()
	var bundle_files: Array[String] = ["manifest.cfg"]
	var mesh_idx := 0
	var tex_hash := {}
	var tex_count := 0
	var total_tris := 0
	var raw_tris := 0
	var total_mesh_bytes := 0
	var t1 := Time.get_ticks_msec()
	for mi in holder.get_children():
		if not (mi is MeshInstance3D):
			continue
		var mesh: ArrayMesh = mi.mesh
		if mesh == null or mesh.get_surface_count() == 0:
			continue
		var arrays := mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if indices.is_empty() or verts.is_empty():
			continue
		if normals.size() != verts.size():
			normals.resize(verts.size())
		if uvs.size() != verts.size():
			uvs.resize(verts.size())
		raw_tris += indices.size() / 3
		# Keep everything near the track at full detail (road, kerbs, walls, barriers,
		# fences, trees, bushes, grass, gravel, lines); simplify only the big background
		# props; drop spectators / vehicles / small clutter entirely.
		var lname := str(mi.name).to_lower()
		var keep := false
		for k in ["asph", "line", "groove", "kerb", "curb", "walls", "barriers", "jersey", "fences", "trees", "bushes", "grails", "sand", "carpet", "road-ext", "grass"]:
			if lname.contains(k):
				keep = true
				break
		var drop := false
		for k in ["driver_suit", "driver_face", "marshall", "tractor", "vehicles", "tv_stuff", "gazebo"]:
			if lname.contains(k):
				drop = true
				break
		# Decals that do not survive a plain import (rubbered racing line / brake marks
		# 'groove', baked AO overlays, test planes): left out in every quality tier.
		var always_drop := false
		for k in ["groove", "new_ao", "transp", "diss"]:
			if lname.contains(k):
				always_drop = true
				break
		if always_drop or (drop and not keep_all):
			continue
		if not keep_all and not keep and ratio < 0.999 and indices.size() / 3 > 400:
			var s: Dictionary = bridge.simplify_mesh(verts, normals, uvs, indices, ratio)
			verts = s["verts"]
			normals = s["normals"]
			uvs = s["uvs"]
			indices = s["indices"]
		if indices.size() < 3:
			continue
		# ---- mesh file ----
		var mrel := "mesh/m%03d.bin" % mesh_idx
		bundle_files.append(mrel)
		var mpath := abs_out.path_join(mrel)
		var f := FileAccess.open(mpath, FileAccess.WRITE)
		if f == null:
			print("ERR cannot write ", mpath)
			return 1
		f.store_buffer("LPM1".to_ascii_buffer())
		f.store_32(verts.size())
		f.store_32(indices.size())
		var fb := PackedFloat32Array()
		fb.resize(verts.size() * 3)
		for i in verts.size():
			fb[i * 3] = verts[i].x
			fb[i * 3 + 1] = verts[i].y
			fb[i * 3 + 2] = verts[i].z
		f.store_buffer(fb.to_byte_array())
		for i in verts.size():
			fb[i * 3] = normals[i].x
			fb[i * 3 + 1] = normals[i].y
			fb[i * 3 + 2] = normals[i].z
		f.store_buffer(fb.to_byte_array())
		var ub := PackedFloat32Array()
		ub.resize(verts.size() * 2)
		for i in verts.size():
			ub[i * 2] = uvs[i].x
			ub[i * 2 + 1] = uvs[i].y
		f.store_buffer(ub.to_byte_array())
		f.store_buffer(indices.to_byte_array())
		f.close()
		total_mesh_bytes += FileAccess.get_file_as_bytes(mpath).size()
		# ---- material ----
		var mat: StandardMaterial3D = mi.material_override
		var color := Color(1, 1, 1)
		var alpha := 1.0
		var transparency: int = BaseMaterial3D.TRANSPARENCY_DISABLED
		var alpha_scissor_threshold: float = 0.4
		var unshaded := false
		var tex_file := ""
		if mat != null:
			color = mat.albedo_color
			alpha = color.a
			transparency = mat.transparency
			alpha_scissor_threshold = mat.alpha_scissor_threshold
			unshaded = mat.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
			var tex := mat.albedo_texture
			if tex != null:
				var img: Image = tex.get_image()
				if img != null:
					if img.is_compressed():
						img.decompress()
					var w := img.get_width()
					var h := img.get_height()
					var big := false
					for bk in ["asph", "road", "line", "kerb", "curb", "groove", "grass"]:
						if lname.contains(bk):
							big = true
							break
					var lim := big_tex if big else max_tex
					if lim > 0 and (w > lim or h > lim):
						var sc := float(lim) / float(maxi(w, h))
						img.resize(maxi(int(w * sc), 1), maxi(int(h * sc), 1), Image.INTERPOLATE_LANCZOS)
					var png := img.save_png_to_buffer()
					var key := "%d_%d" % [png.size(), hash(png)]
					if not tex_hash.has(key):
						var trel := "tex/t%03d.bin" % tex_count
						var tf := FileAccess.open(abs_out.path_join(trel), FileAccess.WRITE)
						if tf != null:
							tf.store_buffer(png)
							tf.close()
							tex_hash[key] = trel
							bundle_files.append(trel)
							tex_count += 1
					tex_file = str(tex_hash.get(key, ""))
		var sec := "mesh_%d" % mesh_idx
		# Asphalt reads too dark with plain albedo (AC's shader adds sky reflection):
		# lift the road / kerb / line materials a little for the bright AC daytime look.
		var out_color := color
		if lname.contains("asph") or lname.contains("road-ext") or lname.contains("line") or lname.contains("kerb") or lname.contains("curb"):
			out_color = Color(color.r * 1.45, color.g * 1.45, color.b * 1.5, color.a)
		elif lname.contains("grass") or lname.contains("trees") or lname.contains("bushes") or lname.contains("grails"):
			out_color = Color(color.r * 1.15, color.g * 1.15, color.b * 1.15, color.a)
		manifest.set_value(sec, "file", mrel)
		manifest.set_value(sec, "tex", tex_file)
		manifest.set_value(sec, "color", out_color)
		manifest.set_value(sec, "alpha", alpha)
		manifest.set_value(sec, "unshaded", unshaded)
		manifest.set_value(sec, "transparency", transparency)
		manifest.set_value(sec, "alpha_scissor_threshold", alpha_scissor_threshold)
		total_tris += indices.size() / 3
		mesh_idx += 1
		if mesh_idx % 10 == 0:
			print("EXPORT progress: %d meshes, %d textures" % [mesh_idx, tex_count])
	manifest.set_value("info", "count", mesh_idx)
	manifest.set_value("info", "tris", total_tris)
	manifest.set_value("info", "ratio", ratio)
	manifest.set_value("info", "tex", max_tex)
	manifest.set_value("info", "mode", mode)
	manifest.set_value("info", "schema", 2)
	var merr := manifest.save(abs_out.path_join("manifest.cfg"))
	if merr != OK or not Inventory.write(out_dir, bundle_files):
		return 1
	print("EXPORT done in %d ms: meshes=%d tris=%d (raw %d, %.0f%%) textures=%d mesh_mb=%.1f manifest_err=%d" % [
		Time.get_ticks_msec() - t1, mesh_idx, total_tris, raw_tris, 100.0 * float(total_tris) / maxf(float(raw_tris), 1.0), tex_count,
		float(total_mesh_bytes) / 1048576.0, merr])
	return 0
