extends SceneTree
## Regression: upgrades replace legacy content, truncated installs repair themselves,
## and a bad update leaves the last complete install intact.

const Cache := preload("res://scripts/bundled_cache.gd")
var _ok: bool = true

func _initialize() -> void:
	_run()

func _run() -> void:
	var base: String = "user://cache_regression_%d" % Time.get_ticks_usec()
	var source: String = base.path_join("source")
	var destination: String = base.path_join("installed")
	_write(source.path_join("payload.txt"), "revision-one")
	_inventory(source)
	_write(destination.path_join("payload.txt"), "legacy")
	_write(destination.path_join(".ready"), "ok")
	var installed: String = await Cache.ensure_directory(source, destination)
	_check(not installed.is_empty() and FileAccess.get_file_as_string(destination.path_join("payload.txt")) == "revision-one", "legacy cache migration")
	_write(source.path_join("payload.txt"), "revision-two")
	_inventory(source)
	installed = await Cache.ensure_directory(source, destination)
	_check(not installed.is_empty() and FileAccess.get_file_as_string(destination.path_join("payload.txt")) == "revision-two", "same-size source update")
	_write(destination.path_join("payload.txt"), "")
	installed = await Cache.ensure_directory(source, destination)
	_check(not installed.is_empty() and FileAccess.get_file_as_string(destination.path_join("payload.txt")) == "revision-two", "repair truncated install")
	# Give the update a different revision but retain an invalid file digest.
	var broken: ConfigFile = ConfigFile.new()
	broken.load(source.path_join(Cache.INVENTORY))
	broken.set_value("bundle", "build", "broken")
	broken.save(source.path_join(Cache.INVENTORY))
	_write(source.path_join("payload.txt"), "corrupted!!!")
	installed = await Cache.ensure_directory(source, destination)
	_check(installed.is_empty() and FileAccess.get_file_as_string(destination.path_join("payload.txt")) == "revision-two", "failed update preserves old install")
	installed = await Cache.ensure_directory(source, "res://")
	_check(installed.is_empty(), "reject destination outside owned user data")
	var archive: String = base.path_join("pack.zip")
	var zip_destination: String = base.path_join("unzipped")
	_zip(archive, "zip-first")
	installed = await Cache.ensure_zip(archive, zip_destination)
	_check(not installed.is_empty() and FileAccess.get_file_as_string(zip_destination.path_join("payload.txt")) == "zip-first", "archive install")
	_zip(archive, "zip-next!")
	installed = await Cache.ensure_zip(archive, zip_destination)
	_check(not installed.is_empty() and FileAccess.get_file_as_string(zip_destination.path_join("payload.txt")) == "zip-next!", "archive upgrade")
	Cache._remove_owned_tree(base)
	print("BUNDLE_CACHE_OK" if _ok else "BUNDLE_CACHE_FAIL")
	quit(0 if _ok else 1)

func _check(condition: bool, label: String) -> void:
	print("CACHE_CHECK %s %s" % [label, "PASS" if condition else "FAIL"])
	_ok = condition and _ok

func _write(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()

func _inventory(source: String) -> void:
	var config: ConfigFile = ConfigFile.new()
	config.set_value("bundle", "schema", 1)
	var path: String = source.path_join("payload.txt")
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	config.set_value("files", "payload.txt", [file.get_length(), FileAccess.get_sha256(path)])
	file.close()
	config.save(source.path_join(Cache.INVENTORY))

func _zip(path: String, text: String) -> void:
	var zip: ZIPPacker = ZIPPacker.new()
	zip.open(path)
	zip.start_file("payload.txt")
	zip.write_file(text.to_utf8_buffer())
	zip.close_file()
	zip.close()
