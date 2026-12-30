extends RefCounted
## Build-time inventory shared by the exporter and APK preparation.

static func write(folder: String, files: Array[String]) -> bool:
	files.sort()
	var inventory: ConfigFile = ConfigFile.new()
	inventory.set_value("bundle", "schema", 1)
	for relative: String in files:
		var path: String = folder.path_join(relative)
		var file: FileAccess = FileAccess.open(path, FileAccess.READ)
		if file == null:
			push_error("Missing bundle asset: " + path)
			return false
		inventory.set_value("files", relative, [file.get_length(), FileAccess.get_sha256(path)])
		file.close()
	var error: Error = inventory.save(folder.path_join("bundle.cfg"))
	print("CONTENT_INVENTORY %s files=%d" % [folder, files.size()])
	return error == OK
