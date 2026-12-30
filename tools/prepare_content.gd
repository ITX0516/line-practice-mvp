extends SceneTree
## Deterministic inventories let APK loads detect updates without hashing all assets at
## every launch. Run after changing/exporting bundles and before packaging.

const Inventory := preload("res://tools/bundle_inventory.gd")

func _initialize() -> void:
	var ok: bool = true
	for pack: String in ["spa_visual", "spa_visual_perf", "spa_visual_full"]:
		var folder: String = "res://track_data/" + pack
		if FileAccess.file_exists(folder.path_join("manifest.cfg")):
			ok = _visual_inventory(folder) and ok
	var physics: String = "res://track_data/spa"
	if FileAccess.file_exists(physics.path_join("3.kn5")):
		var files: Array[String] = []
		_collect(physics, "", files)
		ok = Inventory.write(physics, files) and ok
	print("CONTENT_PREPARE_OK" if ok else "CONTENT_PREPARE_FAIL")
	quit(0 if ok else 1)

func _visual_inventory(folder: String) -> bool:
	var manifest: ConfigFile = ConfigFile.new()
	if manifest.load(folder.path_join("manifest.cfg")) != OK:
		return false
	var files: Array[String] = ["manifest.cfg"]
	for i: int in int(manifest.get_value("info", "count", 0)):
		for key: String in ["file", "tex"]:
			var relative: String = str(manifest.get_value("mesh_%d" % i, key, ""))
			if not relative.is_empty() and not files.has(relative):
				files.append(relative)
	return Inventory.write(folder, files)

func _collect(folder: String, relative: String, files: Array[String]) -> void:
	var directory: DirAccess = DirAccess.open(folder.path_join(relative))
	for file: String in directory.get_files():
		if not file.begins_with(".") and file != "bundle.cfg":
			files.append(relative.path_join(file))
	for child: String in directory.get_directories():
		_collect(folder, relative.path_join(child), files)

