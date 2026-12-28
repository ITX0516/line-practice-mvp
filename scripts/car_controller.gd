extends Node3D
## rustyAC Vanilla physics wrapper: Assetto Corsa's own car physics (1:1 port, 333.33 Hz).
##
## The physics runs in the Rust GDExtension node `Physics` (class RustyACCar, see
## addons/rustyac_physics and native/rustyac_bridge). Godot only renders, reads touch /
## keyboard input, and keeps its default 60 Hz physics tick: every tick this script hands
## `delta` to the extension, which runs as many 3 ms AC steps as fit in an accumulator.
##
## The car's AC data (car.ini, tyres.ini, drivetrain.ini, ...) is read from the user's own
## Assetto Corsa install (or a data folder given by RUSTYAC_CAR_DATA). It is never bundled
## with this project.

## AC physics step, s.
const STEP_S := 0.003

@export var car_model: String = "ks_toyota_gt86"
@export var spawn_position: Vector3 = Vector3(55.0, 0.0, 0.0)
@export var spawn_yaw: float = PI
## Asphalt ring of the flat ground: keep in sync with scripts/track_builder.gd
## (ellipse radii and half of track_width). Off the ring the surface is grass.
@export var track_radius_x: float = 55.0
@export var track_radius_z: float = 35.0
@export var track_half_width: float = 5.0

var _physics
var _loaded: bool = false
var _load_error: String = ""
var _data_path: String = ""
var _model: String = ""
var _steer: float = 0.0
var _throttle: float = 0.0
var _brake: float = 0.0
var _steps_last_tick: int = 0
var _steps_total: int = 0
var _file_dialog: FileDialog

func _ready() -> void:
	_physics = get_node_or_null("Physics")
	if _physics == null:
		_load_error = "缺少 Physics 节点（RustyACCar 扩展未加载）"
		push_error(_load_error)
		return
	_model = _requested_model()
	_data_path = _resolve_car_data(_model)
	if _data_path == "":
		_load_error = "找不到 Assetto Corsa 车辆数据：%s\n请把 AC 的 data.acd 拷到手机，点『选择 data.acd』；桌面上也可设置 RUSTYAC_CAR_DATA 或 AC_ROOT" % _model
		push_warning(_load_error)
		return
	_loaded = _load_car()

func _load_car() -> bool:
	var err := str(_physics.load_car(_data_path, track_radius_x, track_radius_z, track_half_width))
	if err != "":
		_load_error = err
		push_error("rustyAC 加载失败：" + err)
		return false
	_physics.reset_car(spawn_position, spawn_yaw)
	_steps_total = int(_physics.get_step_count())
	_steps_last_tick = 0
	return true

func _physics_process(delta: float) -> void:
	# Keyboard fallback for desktop testing (arrow keys).
	var k_throttle: float = Input.get_action_strength("ui_up")
	var k_brake: float = Input.get_action_strength("ui_down")
	var k_steer: float = Input.get_axis("ui_left", "ui_right")
	var th: float = maxf(_throttle, k_throttle)
	var br: float = maxf(_brake, k_brake)
	var st: float = _steer
	if absf(k_steer) > 0.01:
		st = k_steer
	if not _loaded:
		return
	_physics.set_controls(st, th, br)
	_steps_last_tick = int(_physics.advance(delta))
	_steps_total += _steps_last_tick

func _process(_delta: float) -> void:
	if _loaded:
		# Pose interpolated between the last two 3 ms physics steps.
		global_transform = _physics.sample_transform()

## Touch controls (steer -1..1, throttle 0..1, brake 0..1).
func set_controls(steer: float, throttle: float, brake: float) -> void:
	_steer = clampf(steer, -1.0, 1.0)
	_throttle = clampf(throttle, 0.0, 1.0)
	_brake = clampf(brake, 0.0, 1.0)

func reset_car() -> void:
	if _loaded:
		_physics.reset_car(spawn_position, spawn_yaw)
		_steps_total = int(_physics.get_step_count())
		_steps_last_tick = 0

func is_loaded() -> bool:
	return _loaded

## True while the car has no AC data yet (HUD shows the "pick data.acd" button).
func needs_car_data() -> bool:
	return not _loaded

## Opens the system file picker to install the car's `data.acd` into user://car_data/<model>/.
## On Android this is how the player supplies the Kunos data (it is never shipped in the APK);
## on desktop it also works (same native dialog).
func pick_car_data() -> void:
	if _file_dialog != null:
		return
	_file_dialog = FileDialog.new()
	_file_dialog.use_native_dialog = true
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.title = "选择 Assetto Corsa 车辆的 data.acd"
	_file_dialog.add_filter("*.acd", "Assetto Corsa data.acd")
	_file_dialog.file_selected.connect(_on_data_file_selected)
	_file_dialog.canceled.connect(_on_data_file_canceled)
	add_child(_file_dialog)
	_file_dialog.popup_centered(Vector2i(900, 600))

func _on_data_file_canceled() -> void:
	_close_file_dialog()

func _on_data_file_selected(path: String) -> void:
	var err := _install_data_file(path)
	_close_file_dialog()
	if err != "":
		_load_error = err
		push_error(err)
		return
	_data_path = ProjectSettings.globalize_path("user://car_data/%s/data" % _model)
	_load_error = ""
	_loaded = _load_car()

func _close_file_dialog() -> void:
	if _file_dialog != null:
		_file_dialog.queue_free()
		_file_dialog = null

## Copies the picked data.acd into user://car_data/<model>/data.acd.
func _install_data_file(src: String) -> String:
	var dir := "user://car_data/%s" % _model
	var mk := DirAccess.make_dir_recursive_absolute(dir)
	if mk != OK and mk != ERR_ALREADY_EXISTS:
		return "无法创建目录 %s (%d)" % [dir, mk]
	if DirAccess.copy_absolute(src, dir.path_join("data.acd")) != OK:
		return "复制 data.acd 失败：%s" % src
	return ""

func get_speed_kmh() -> float:
	if not _loaded:
		return 0.0
	return float(_physics.get_state().get("speed_kmh", 0.0))

## Text for the HUD: physics status, step counts, gear and rpm.
func get_hud_text() -> String:
	if not _loaded:
		return "物理: rustyAC 未加载\n" + _load_error
	var s: Dictionary = _physics.get_state()
	var gear_raw := int(s.get("gear", 1))
	var gear_txt := "R" if gear_raw == 0 else ("N" if gear_raw == 1 else str(gear_raw - 1))
	var on_track: bool = bool(s.get("on_track", true))
	return "物理: rustyAC Vanilla (AC 1:1) · 333.33 Hz · 本帧 %d 步 · 累计 %d 步\n车辆 %s · 档位 %s · %d rpm%s" % [
		_steps_last_tick, _steps_total, _model, gear_txt, int(s.get("rpm", 0.0)),
		"" if on_track else " · 草地(低抓地)",
	]

func _requested_model() -> String:
	for arg in OS.get_cmdline_args():
		if arg.begins_with("--car="):
			return arg.substr(6)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--car="):
			return arg.substr(6)
	var env_model := OS.get_environment("RUSTYAC_CAR")
	if env_model != "":
		return env_model
	return car_model

## A data folder holding car.ini (or a car folder with data.acd / data).
func _resolve_car_data(model: String) -> String:
	var direct := OS.get_environment("RUSTYAC_CAR_DATA")
	if direct != "":
		return direct
	# 1) Data the player installed into user://car_data/<model>/ (data.acd or data/car.ini):
	#    on Android this is the only source; on desktop it overrides the AC install.
	var user_dir := "user://car_data/%s" % model
	if _has_car_data(user_dir):
		return ProjectSettings.globalize_path(user_dir.path_join("data"))
	# 2) Optional copy next to the project (git-ignored): res://car_data/<model>/data
	var local := ProjectSettings.globalize_path("res://car_data/%s/data" % model)
	if DirAccess.dir_exists_absolute(local):
		return local
	# 3) The user's Assetto Corsa install (desktop).
	for root in _ac_roots():
		var car_dir := String(root).path_join("content/cars").path_join(model)
		var data_dir := car_dir.path_join("data")
		if DirAccess.dir_exists_absolute(data_dir) or FileAccess.file_exists(car_dir.path_join("data.acd")):
			return data_dir
	return ""

func _has_car_data(dir: String) -> bool:
	return FileAccess.file_exists(dir.path_join("data.acd")) or FileAccess.file_exists(dir.path_join("data/car.ini"))

## Assetto Corsa install folders: AC_ROOT, then Steam libraries found in libraryfolders.vdf.
func _ac_roots() -> PackedStringArray:
	var roots := PackedStringArray()
	var env_root := OS.get_environment("AC_ROOT")
	if env_root != "":
		roots.append(env_root)
	var steam_dirs := [
		"C:/Program Files (x86)/Steam", "C:/Program Files/Steam",
		"D:/Steam", "E:/Steam", "F:/Steam", "G:/Steam",
	]
	var libs := PackedStringArray()
	for sd in steam_dirs:
		libs.append(sd)
		var vdf: String = String(sd).path_join("steamapps/libraryfolders.vdf")
		if FileAccess.file_exists(vdf):
			var text := FileAccess.get_file_as_string(vdf)
			var re := RegEx.new()
			re.compile("\"path\"\\s+\"([^\"]+)\"")
			for m in re.search_all(text):
				libs.append(m.get_string(1).replace("\\\\", "/"))
	for lib in libs:
		var ac := String(lib).path_join("steamapps/common/assettocorsa")
		if not roots.has(ac):
			roots.append(ac)
	return roots
