extends RefCounted
## Installs owned bundles through a staging directory. The inventory identifies content;
## an interrupted update never makes a partially copied directory current.

const INVENTORY: String = "bundle.cfg"
const RECEIPT: String = "bundle-cache.cfg"

static func ensure_directory(source: String, destination: String, progress: Callable = Callable()) -> String:
	var inventory: ConfigFile = ConfigFile.new()
	if inventory.load(source.path_join(INVENTORY)) != OK or int(inventory.get_value("bundle", "schema", 0)) != 1 or not inventory.has_section("files"):
		push_warning("Bundle inventory missing: %s. Run tools/prepare_content.gd." % source)
		return ""
	var files: Dictionary = {}
	for relative: String in inventory.get_section_keys("files"):
		if not _safe_relative(relative):
			return ""
		var record: Array = inventory.get_value("files", relative, [])
		if record.size() != 2 or int(record[0]) < 0 or str(record[1]).length() != 64:
			return ""
		files[relative] = record
	var revision: String = FileAccess.get_sha256(source.path_join(INVENTORY))
	if files.is_empty() or not _allowed_destination(destination):
		return ""
	if _is_current(destination, revision, files):
		return ProjectSettings.globalize_path(destination)
	var staging: String = _prepare(destination)
	if staging.is_empty():
		return ""
	var total: int = 0
	for record: Array in files.values():
		total += int(record[0])
	var copied: int = 0
	var last_yield: int = Time.get_ticks_msec()
	for relative: String in files:
		var input: FileAccess = FileAccess.open(source.path_join(relative), FileAccess.READ)
		if input == null or input.get_length() != int(files[relative][0]):
			push_warning("Bundle source changed; regenerate inventory: " + relative)
			return ""
		var bytes: PackedByteArray = input.get_buffer(input.get_length())
		input.close()
		var path: String = staging.path_join(relative)
		if not _write_bytes(path, bytes) or FileAccess.get_sha256(path) != str(files[relative][1]):
			push_warning("Bundle copy failed verification: " + relative)
			return ""
		copied += bytes.size()
		if progress.is_valid():
			progress.call(float(copied) / maxf(float(total), 1.0))
		if Time.get_ticks_msec() - last_yield > 80:
			await (Engine.get_main_loop() as SceneTree).process_frame
			last_yield = Time.get_ticks_msec()
	return _publish(staging, destination, revision, files)

static func ensure_zip(archive: String, destination: String, progress: Callable = Callable()) -> String:
	if not FileAccess.file_exists(archive) or not _allowed_destination(destination):
		return ""
	var revision: String = FileAccess.get_sha256(archive)
	var previous: ConfigFile = ConfigFile.new()
	var files: Dictionary = {}
	if previous.load(destination.path_join(RECEIPT)) == OK and previous.has_section("files"):
		for relative: String in previous.get_section_keys("files"):
			files[relative] = previous.get_value("files", relative)
	if not files.is_empty() and _is_current(destination, revision, files):
		return ProjectSettings.globalize_path(destination)
	var zip: ZIPReader = ZIPReader.new()
	if zip.open(archive) != OK:
		return ""
	var staging: String = _prepare(destination)
	if staging.is_empty():
		zip.close()
		return ""
	files.clear()
	var entries: PackedStringArray = zip.get_files()
	var count: int = 0
	var last_yield: int = Time.get_ticks_msec()
	for relative: String in entries:
		if relative.ends_with("/"):
			continue
		if not _safe_relative(relative):
			zip.close()
			return ""
		var bytes: PackedByteArray = zip.read_file(relative)
		var path: String = staging.path_join(relative)
		if not _write_bytes(path, bytes):
			zip.close()
			return ""
		files[relative] = [bytes.size(), FileAccess.get_sha256(path)]
		count += 1
		if progress.is_valid():
			progress.call(float(count) / maxf(float(entries.size()), 1.0))
		if Time.get_ticks_msec() - last_yield > 80:
			await (Engine.get_main_loop() as SceneTree).process_frame
			last_yield = Time.get_ticks_msec()
	zip.close()
	if files.is_empty():
		return ""
	return _publish(staging, destination, revision, files)

static func _safe_relative(path: String) -> bool:
	return not path.is_empty() and not path.is_absolute_path() and not path.contains("\\") and not ".." in path.split("/") and path != RECEIPT

static func _allowed_destination(path: String) -> bool:
	if not path.begins_with("user://"):
		return false
	var relative: String = path.substr(7).trim_suffix("/")
	return not relative.is_empty() and not relative.begins_with("/") and not relative.contains("\\") and not "." in relative.split("/") and not ".." in relative.split("/")

static func _is_current(destination: String, revision: String, files: Dictionary) -> bool:
	var receipt: ConfigFile = ConfigFile.new()
	if receipt.load(destination.path_join(RECEIPT)) != OK or str(receipt.get_value("bundle", "revision", "")) != revision:
		return false
	for relative: String in files:
		if not _safe_relative(relative):
			return false
		var record: Array = files[relative]
		if record.size() != 2:
			return false
		var file: FileAccess = FileAccess.open(destination.path_join(relative), FileAccess.READ)
		if file == null or file.get_length() != int(record[0]):
			return false
	return true

static func _write_bytes(path: String, bytes: PackedByteArray) -> bool:
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
		return false
	var output: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if output == null:
		return false
	output.store_buffer(bytes)
	output.flush()
	var error: Error = output.get_error()
	output.close()
	return error == OK

static func _prepare(destination: String) -> String:
	var previous: String = destination + ".previous"
	if not DirAccess.dir_exists_absolute(destination) and DirAccess.dir_exists_absolute(previous):
		if DirAccess.rename_absolute(previous, destination) != OK:
			return ""
	var staging: String = destination + ".pending"
	if not _remove_owned_tree(staging) or DirAccess.make_dir_recursive_absolute(staging) != OK:
		return ""
	return staging

static func _publish(staging: String, destination: String, revision: String, files: Dictionary) -> String:
	var receipt: ConfigFile = ConfigFile.new()
	receipt.set_value("bundle", "revision", revision)
	for relative: String in files:
		receipt.set_value("files", relative, files[relative])
	if receipt.save(staging.path_join(RECEIPT)) != OK:
		return ""
	var previous: String = destination + ".previous"
	if not _remove_owned_tree(previous):
		return ""
	var had_previous: bool = DirAccess.dir_exists_absolute(destination)
	if had_previous and DirAccess.rename_absolute(destination, previous) != OK:
		return ""
	if DirAccess.rename_absolute(staging, destination) != OK:
		if had_previous:
			DirAccess.rename_absolute(previous, destination)
		return ""
	_remove_owned_tree(previous)
	return ProjectSettings.globalize_path(destination)

## Only callers' owned user:// cache directories can reach this recursive operation.
static func _remove_owned_tree(path: String) -> bool:
	if not _allowed_destination(path):
		return false
	if not DirAccess.dir_exists_absolute(path):
		return true
	var directory: DirAccess = DirAccess.open(path)
	if directory == null:
		return false
	# Hidden files (.ready and other dotfiles) are skipped by get_files() on Linux.
	directory.include_hidden = true
	for file: String in directory.get_files():
		if DirAccess.remove_absolute(path.path_join(file)) != OK:
			return false
	for child: String in directory.get_directories():
		if not _remove_owned_tree(path.path_join(child)):
			return false
	return DirAccess.remove_absolute(path) == OK
