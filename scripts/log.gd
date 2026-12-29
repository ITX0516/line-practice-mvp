extends Node
## Built-in text log (autoload `Log`).
##
## Everything the game prints — `print`, `push_warning`, `push_error`, script errors and the
## Rust extension's `godot_print!` — is written to a text file, one per run:
##   user://logs/lp_YYYYMMDD_HHMMSS.log   (last 8 runs kept)
## On Android the same lines are mirrored to
##   /storage/emulated/0/Android/data/com.linepractice.mvp/files/logs/
## which a file manager / USB / adb can reach (`Log.get_public_path()`).
## The main menu's "日志" panel shows the file and copies it to the clipboard.
##
## Use `Log.info("...")` for milestones (load timings, scene changes); it prints like `print`
## and therefore lands in the file through the same sink.

const PACKAGE := "com.linepractice.mvp"
const ANDROID_LOGS := "/storage/emulated/0/Android/data/%s/files/logs" % PACKAGE
const KEEP_RUNS := 8
const USER_DIR := "user://logs"

class Sink extends Logger:
	var log
	var busy := false

	func _log_error(function: String, file: String, line: int, code: String, rationale: String, editor_notify: bool, error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
		if log == null or busy:
			return
		var kind := "ERROR" if error_type == 0 else ("WARNING" if error_type == 1 else "ERROR")
		var msg := code
		if rationale != "":
			msg += " | " + rationale
		var where := function
		if file != "":
			where = "%s:%d %s" % [file.get_file(), line, function]
		if where != "":
			msg += "  @ " + where
		for bt in script_backtraces:
			var s := str(bt)
			if s != "":
				msg += "\n    " + s.strip_edges().replace("\n", "\n    ")
		busy = true
		log._write(kind, msg)
		busy = false

	func _log_message(message: String, error: bool) -> void:
		if log == null or busy:
			return
		busy = true
		log._write("ERROR" if error else "INFO", message.trim_suffix("\n"))
		busy = false

var _file: FileAccess
var _mirror: FileAccess
var _sink: Sink
var _path := ""
var _mirror_path := ""
var _busy := false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	DirAccess.make_dir_recursive_absolute(USER_DIR)
	_prune()
	var stamp := Time.get_datetime_string_from_system().replace("-", "").replace(":", "").replace("T", "_")
	_path = USER_DIR.path_join("lp_%s.log" % stamp)
	_file = FileAccess.open(_path, FileAccess.WRITE)
	if OS.has_feature("android"):
		# The app's own external files folder: writable without any permission.
		var dir := ANDROID_LOGS
		if DirAccess.make_dir_recursive_absolute(dir) == OK:
			_mirror_path = dir.path_join("lp_%s.log" % stamp)
			_mirror = FileAccess.open(_mirror_path, FileAccess.WRITE)
	_sink = Sink.new()
	_sink.log = self
	OS.add_logger(_sink)
	_write("INFO", "==== Line Practice log ====")
	_write("INFO", "version: %s  engine: %s" % [str(ProjectSettings.get_setting("application/config/version", "?")), Engine.get_version_info().get("string", "?")])
	_write("INFO", "os: %s %s  model: %s  cpu: %s" % [OS.get_name(), OS.get_version(), OS.get_model_name(), OS.get_processor_name()])
	_write("INFO", "screen: %s  renderer: %s  adapter: %s" % [str(DisplayServer.window_get_size()), str(RenderingServer.get_current_rendering_method()), str(RenderingServer.get_video_adapter_name())])
	_write("INFO", "user dir: %s" % OS.get_user_data_dir())
	_write("INFO", "log file: %s" % ProjectSettings.globalize_path(_path))
	if _mirror_path != "":
		_write("INFO", "public log: %s" % _mirror_path)

func _prune() -> void:
	var dir := DirAccess.open(USER_DIR)
	if dir == null:
		return
	var names: Array[String] = []
	for f in dir.get_files():
		if f.begins_with("lp_") and f.ends_with(".log"):
			names.append(f)
	names.sort()
	while names.size() >= KEEP_RUNS:
		dir.remove(names.pop_front())

func _stamp() -> String:
	return "%s.%03d" % [Time.get_time_string_from_system(), Time.get_ticks_msec() % 1000]

func _write(level: String, text: String) -> void:
	if _file == null:
		return
	for line in text.split("\n"):
		var entry := "[%s] %-7s %s\n" % [_stamp(), level, line]
		_file.store_string(entry)
		if _mirror != null:
			_mirror.store_string(entry)
	_file.flush()
	if _mirror != null:
		_mirror.flush()

## Milestone message: printed (so the console shows it) and captured by the log sink.
func info(text: String) -> void:
	print("[LP] " + text)

## Absolute path of this run's log file (in user://logs/).
func get_log_path() -> String:
	return ProjectSettings.globalize_path(_path)

## Path of the mirror on Android external storage ("" when not available).
func get_public_path() -> String:
	return _mirror_path

## Last `max_lines` lines of the log file (for the in-game viewer).
func read_tail(max_lines: int = 300) -> String:
	if _path == "" or not FileAccess.file_exists(_path):
		return ""
	var text := FileAccess.get_file_as_string(_path)
	var lines := text.split("\n")
	if lines.size() > max_lines:
		lines = lines.slice(lines.size() - max_lines)
	return "\n".join(lines)

func _exit_tree() -> void:
	if _sink != null:
		OS.remove_logger(_sink)
		_sink = null
	if _file != null:
		_file.flush()
		_file.close()
		_file = null
	if _mirror != null:
		_mirror.flush()
		_mirror.close()
		_mirror = null
