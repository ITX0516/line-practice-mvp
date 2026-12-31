extends SceneTree
## Deterministic inventories let APK loads detect updates without hashing all assets at
## every launch. Run after changing/exporting bundles and before packaging.

const Inventory := preload("res://tools/bundle_inventory.gd")

func _initialize() -> void:
	if "--prepare-imports-only" in OS.get_cmdline_user_args():
		var prepared: bool = _protect_raw_csv("res://track_data/spa")
		print("RAW_ASSETS_PREPARE_OK" if prepared else "RAW_ASSETS_PREPARE_FAIL")
		quit(0 if prepared else 1)
		return
	var ok: bool = true
	for model: String in DirAccess.get_directories_at("res://car_data"):
		var car_folder: String = "res://car_data/" + model
		if FileAccess.file_exists(car_folder.path_join("data.acd")):
			var car_files: Array[String] = []
			_collect(car_folder, "", car_files)
			ok = Inventory.write(car_folder, car_files) and ok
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
		if not file.begins_with(".") and file != "bundle.cfg" and not file.ends_with(".import") and not file.ends_with(".translation"):
			files.append(relative.path_join(file))
	for child: String in directory.get_directories():
		_collect(folder, relative.path_join(child), files)

## AC's CSV files are native simulation data. Godot otherwise imports them as
## translation tables and removes the originals when exporting the APK.
func _protect_raw_csv(folder: String) -> bool:
	if not DirAccess.dir_exists_absolute(folder):
		return true
	for file: String in DirAccess.get_files_at(folder):
		if not file.ends_with(".csv"):
			continue
		var path: String = folder.path_join(file) + ".import"
		var config: ConfigFile = ConfigFile.new()
		if config.load(path) == OK and config.get_value("remap", "importer", "") == "keep":
			continue
		config.clear()
		config.set_value("remap", "importer", "keep")
		if config.save(path) != OK:
			push_error("Cannot preserve raw simulation file: " + file)
			return false
	for child: String in DirAccess.get_directories_at(folder):
		if not child.begins_with(".") and not _protect_raw_csv(folder.path_join(child)):
			return false
	return true
